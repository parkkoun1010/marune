#if DEBUG
import Foundation
import SwiftData
import SwiftUI

enum CoreLoopBuild2ValidationScenario: String, CaseIterable, Identifiable, Sendable {
    case journeyA = "a"
    case journeyB = "b"

    var id: String { rawValue }

    var referenceNow: Date {
        switch self {
        case .journeyA:
            CoreLoopBuild2ValidationFixture.date(hour: 13)
        case .journeyB:
            CoreLoopBuild2ValidationFixture.date(hour: 8, minute: 59)
        }
    }

    var seedNow: Date {
        CoreLoopBuild2ValidationFixture.date(hour: 8, minute: 59)
    }
}

@MainActor
struct CoreLoopBuild2ValidationRuntime {
    let scenario: CoreLoopBuild2ValidationScenario
    let persistence: PersistenceController
    let planningDataSource: PlanningCommandDataSource
    let seed: CoreLoopBuild2ValidationSeed
    let now: @Sendable () -> Date
}

struct CoreLoopBuild2ValidationSeed: Equatable, Sendable {
    let areaID: UUID
    let projectID: UUID
    let primaryWorkItemID: UUID
    let primaryBlockID: UUID
    let unknownWorkItemID: UUID?
    let unknownBlockID: UUID?
    let unrelatedBlockID: UUID?
}

@MainActor
enum CoreLoopBuild2ValidationFixture {
    nonisolated static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }()

    static func open(
        scenario: CoreLoopBuild2ValidationScenario,
        storeURL: URL
    ) async throws -> CoreLoopBuild2ValidationRuntime {
        let clock = CoreLoopBuild2ValidationClock(scenario.seedNow)
        let now: @Sendable () -> Date = { clock.value }
        let persistence = try PersistenceController(
            store: .onDisk(storeURL),
            currentTimeProvider: now
        )
        let seedDataSource = PlanningCommandDataSource(
            store: persistence.planningOwner,
            calendar: calendar,
            currentTimeProvider: now
        )
        let seed: CoreLoopBuild2ValidationSeed
        switch scenario {
        case .journeyA:
            seed = try await seedJourneyA(
                persistence: persistence,
                dataSource: seedDataSource,
                at: scenario.seedNow
            )
        case .journeyB:
            seed = try await seedJourneyB(
                persistence: persistence,
                dataSource: seedDataSource,
                at: scenario.seedNow
            )
        }
        clock.value = scenario.referenceNow
        let planningDataSource = PlanningCommandDataSource(
            store: persistence.planningOwner,
            calendar: calendar,
            currentTimeProvider: now
        )
        return CoreLoopBuild2ValidationRuntime(
            scenario: scenario,
            persistence: persistence,
            planningDataSource: planningDataSource,
            seed: seed,
            now: now
        )
    }

    nonisolated static func date(hour: Int, minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(
            year: 2026,
            month: 9,
            day: 16,
            hour: hour,
            minute: minute
        ))!
    }

    private static func seedJourneyA(
        persistence: PersistenceController,
        dataSource: PlanningCommandDataSource,
        at seedNow: Date
    ) async throws -> CoreLoopBuild2ValidationSeed {
        let area = try fetchOrCreateArea(
            named: "Synthetic QA · Core Loop Build 2 · A",
            persistence: persistence,
            at: seedNow
        )
        let project = try await fetchOrCreateProject(
            titled: "Build 2 · 실행과 수선",
            areaID: area.id,
            persistence: persistence,
            at: seedNow
        )
        let primary = try await fetchOrCreateWorkItem(
            titled: "A · 2시간 집중 블록",
            estimatedMinutes: 120,
            projectID: project.id,
            persistence: persistence,
            at: seedNow
        )
        let unknown = try await fetchOrCreateWorkItem(
            titled: "A · 확인하지 않은 후속 블록",
            estimatedMinutes: 60,
            projectID: project.id,
            persistence: persistence,
            at: seedNow
        )
        let primaryBlockID = try await ensureInitialApprovedBlock(
            for: primary,
            projectID: project.id,
            areaID: area.id,
            durationMinutes: 120,
            start: date(hour: 9),
            end: date(hour: 11),
            dataSource: dataSource,
            persistence: persistence,
            at: seedNow,
            acceptsMovedExistingBlock: false
        )
        let unknownBlockID = try await ensureInitialApprovedBlock(
            for: unknown,
            projectID: project.id,
            areaID: area.id,
            durationMinutes: 60,
            start: date(hour: 11),
            end: date(hour: 12),
            dataSource: dataSource,
            persistence: persistence,
            at: seedNow,
            acceptsMovedExistingBlock: false
        )
        return CoreLoopBuild2ValidationSeed(
            areaID: area.id,
            projectID: project.id,
            primaryWorkItemID: primary.id,
            primaryBlockID: primaryBlockID,
            unknownWorkItemID: unknown.id,
            unknownBlockID: unknownBlockID,
            unrelatedBlockID: nil
        )
    }

    private static func seedJourneyB(
        persistence: PersistenceController,
        dataSource: PlanningCommandDataSource,
        at seedNow: Date
    ) async throws -> CoreLoopBuild2ValidationSeed {
        let area = try fetchOrCreateArea(
            named: "Synthetic QA · Core Loop Build 2 · B",
            persistence: persistence,
            at: seedNow
        )
        let project = try await fetchOrCreateProject(
            titled: "Build 2 · Reality 충돌",
            areaID: area.id,
            persistence: persistence,
            at: seedNow
        )
        let primary = try await fetchOrCreateWorkItem(
            titled: "B · 이동 가능한 기존 계획",
            estimatedMinutes: 60,
            projectID: project.id,
            persistence: persistence,
            at: seedNow
        )
        let primaryBlockID = try await ensureInitialApprovedBlock(
            for: primary,
            projectID: project.id,
            areaID: area.id,
            durationMinutes: 60,
            start: date(hour: 9),
            end: date(hour: 10),
            dataSource: dataSource,
            persistence: persistence,
            at: seedNow,
            acceptsMovedExistingBlock: true
        )
        let unrelatedTitle = "B · 보존할 비관련 고정 일정"
        let context = persistence.container.mainContext
        let unrelatedMatches = try context.fetch(FetchDescriptor<ScheduledBlock>()).filter {
            $0.title == unrelatedTitle && $0.approvalSource == .directUser
        }
        let unrelatedBlockID: UUID
        switch unrelatedMatches.count {
        case 0:
            unrelatedBlockID = try await persistence.planningOwner.createMaruneFixedBlock(
                ScheduleBlockDraft(
                    title: unrelatedTitle,
                    notes: "Synthetic / Core Loop Build 2 QA",
                    plannedStart: date(hour: 12),
                    plannedEnd: date(hour: 13),
                    estimatedMinutes: 60,
                    timeZoneIdentifier: calendar.timeZone.identifier,
                    lifeAreaID: area.id
                ),
                at: seedNow
            ).id
        case 1:
            guard unrelatedMatches[0].plannedStart == date(hour: 12),
                  unrelatedMatches[0].plannedEnd == date(hour: 13) else {
                throw CoreLoopBuild2ValidationError.duplicateSeed("unrelatedBlock")
            }
            unrelatedBlockID = unrelatedMatches[0].id
        default:
            throw CoreLoopBuild2ValidationError.duplicateSeed("unrelatedBlock")
        }
        return CoreLoopBuild2ValidationSeed(
            areaID: area.id,
            projectID: project.id,
            primaryWorkItemID: primary.id,
            primaryBlockID: primaryBlockID,
            unknownWorkItemID: nil,
            unknownBlockID: nil,
            unrelatedBlockID: unrelatedBlockID
        )
    }

    private static func fetchOrCreateArea(
        named name: String,
        persistence: PersistenceController,
        at date: Date
    ) throws -> LifeArea {
        let context = persistence.container.mainContext
        let matches = try context.fetch(FetchDescriptor<LifeArea>()).filter {
            $0.name == name && $0.archivedAt == nil
        }
        switch matches.count {
        case 0:
            return try LifeStructureService(
                context: context,
                operationalGate: persistence.operationalGate
            ).createLifeArea(
                name: name,
                symbolName: "checkmark.shield",
                at: date
            )
        case 1:
            return matches[0]
        default:
            throw CoreLoopBuild2ValidationError.duplicateSeed("lifeArea")
        }
    }

    private static func fetchOrCreateProject(
        titled title: String,
        areaID: UUID,
        persistence: PersistenceController,
        at date: Date
    ) async throws -> Project {
        let context = persistence.container.mainContext
        let matches = try context.fetch(FetchDescriptor<Project>()).filter {
            $0.title == title && $0.lifeArea?.id == areaID && $0.archivedAt == nil
        }
        if matches.isEmpty {
            let receipt = try await persistence.planningOwner.createProject(
                values: ProjectWriteValues(
                    title: title,
                    notes: "Synthetic / Core Loop Build 2 QA",
                    outcome: nil,
                    completionCriteria: nil,
                    deadline: nil,
                    status: .active,
                    paceState: .frontline,
                    lifeAreaID: areaID,
                    activityCategoryID: nil
                ),
                at: date
            )
            guard let project = try context.fetch(FetchDescriptor<Project>()).first(where: {
                $0.id == receipt.id
            }) else {
                throw CoreLoopBuild2ValidationError.missingSeed("project")
            }
            return project
        }
        guard matches.count == 1 else {
            throw CoreLoopBuild2ValidationError.duplicateSeed("project")
        }
        return matches[0]
    }

    private static func fetchOrCreateWorkItem(
        titled title: String,
        estimatedMinutes: Int,
        projectID: UUID,
        persistence: PersistenceController,
        at date: Date
    ) async throws -> WorkItem {
        let context = persistence.container.mainContext
        let matches = try context.fetch(FetchDescriptor<WorkItem>()).filter {
            $0.title == title && $0.project?.id == projectID
        }
        if matches.isEmpty {
            let receipt = try await persistence.planningOwner.createWorkItem(
                values: WorkItemWriteValues(
                    title: title,
                    notes: "Synthetic / Core Loop Build 2 QA",
                    status: .notStarted,
                    estimatedMinutes: estimatedMinutes,
                    isCritical: false,
                    deadline: .none,
                    placement: .project(projectID: projectID)
                ),
                // A minute before the seed clock that approves its block: an item made at the
                // instant of its block reads as an 일정 that + 일정 made (2026-11-23).
                at: date.addingTimeInterval(-60)
            )
            guard let item = try context.fetch(FetchDescriptor<WorkItem>()).first(where: {
                $0.id == receipt.id
            }) else {
                throw CoreLoopBuild2ValidationError.missingSeed("workItem")
            }
            return item
        }
        guard matches.count == 1 else {
            throw CoreLoopBuild2ValidationError.duplicateSeed("workItem")
        }
        return matches[0]
    }

    private static func ensureInitialApprovedBlock(
        for item: WorkItem,
        projectID: UUID,
        areaID: UUID,
        durationMinutes: Int,
        start: Date,
        end: Date,
        dataSource: PlanningCommandDataSource,
        persistence: PersistenceController,
        at date: Date,
        acceptsMovedExistingBlock: Bool
    ) async throws -> UUID {
        let context = persistence.container.mainContext
        let existing = try context.fetch(FetchDescriptor<ScheduledBlock>()).filter {
            $0.semanticWorkItemID == item.id && $0.planState == .planned
        }
        let exactOriginal = existing.filter {
            $0.plannedStart == start
                && $0.plannedEnd == end
                && $0.approvalSource == .planningProposal
        }
        if exactOriginal.count == 1 {
            return exactOriginal[0].id
        }
        if acceptsMovedExistingBlock,
           exactOriginal.isEmpty,
           existing.count == 1,
           let moved = existing.first,
           moved.approvalSource == .planningProposal,
           Int(moved.plannedEnd.timeIntervalSince(moved.plannedStart) / 60)
                == durationMinutes {
            return moved.id
        }
        guard existing.isEmpty else {
            throw CoreLoopBuild2ValidationError.duplicateSeed("scheduledBlock")
        }
        let period = try PlanningTimeInterval(start: start, end: end)
        let workItemRequest = try WorkItemPlanningRequest(
            source: .projectStep(
                workItemID: item.id,
                projectID: projectID,
                lifeAreaID: areaID
            ),
            requestedDuration: PlanningDuration(minutes: durationMinutes),
            selectedPeriod: period,
            placement: .singleBlock
        )
        let cycle = try await dataSource.planningCycle(PlanningRequest(
            now: date,
            horizon: DateInterval(start: date, end: end),
            capacityAuthority: .userRequestedCandidateTime,
            workItemRequest: workItemRequest
        ))
        guard case .proposals(let set) = cycle.outcome,
              let proposal = set.primary else {
            throw CoreLoopBuild2ValidationError.proposalUnavailable(item.id)
        }
        let result = try await dataSource.apply(
            proposal,
            PlanningApproval(
                proposalID: proposal.id,
                proposalFingerprint: PlanningProposalContentIdentity.make(proposal),
                revision: proposal.revision,
                approvedAt: date
            )
        )
        guard case .applied(let success) = result,
              success.createdBlockIDs.count == 1,
              let blockID = success.createdBlockIDs.first else {
            throw CoreLoopBuild2ValidationError.applyDidNotCreateExactBlock(item.id)
        }
        return blockID
    }
}

private final class CoreLoopBuild2ValidationClock: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue: Date

    init(_ value: Date) {
        storedValue = value
    }

    var value: Date {
        get {
            lock.lock()
            defer { lock.unlock() }
            return storedValue
        }
        set {
            lock.lock()
            storedValue = newValue
            lock.unlock()
        }
    }
}

enum CoreLoopBuild2ValidationEnvironment {
    static func activeSessionID(
        scenario: CoreLoopBuild2ValidationScenario,
        defaults: UserDefaults = .standard
    ) -> String {
        let key = sessionDefaultsKey(scenario)
        if let existing = defaults.string(forKey: key),
           UUID(uuidString: existing) != nil {
            return existing
        }
        return rotateSession(scenario: scenario, defaults: defaults)
    }

    @discardableResult
    static func rotateSession(
        scenario: CoreLoopBuild2ValidationScenario,
        defaults: UserDefaults = .standard
    ) -> String {
        let identifier = UUID().uuidString.lowercased()
        defaults.set(identifier, forKey: sessionDefaultsKey(scenario))
        return identifier
    }

    static func storeURL(
        applicationSupportRoot: URL,
        scenario: CoreLoopBuild2ValidationScenario,
        sessionID: String
    ) throws -> URL {
        guard UUID(uuidString: sessionID) != nil else {
            throw CoreLoopBuild2ValidationEnvironmentError.invalidSessionID
        }
        return applicationSupportRoot
            .appendingPathComponent("MaruneValidation", isDirectory: true)
            .appendingPathComponent("CoreLoopBuild2QA", isDirectory: true)
            .appendingPathComponent(scenario.rawValue, isDirectory: true)
            .appendingPathComponent(sessionID.lowercased(), isDirectory: true)
            .appendingPathComponent("Marune.store", isDirectory: false)
    }

    private static func sessionDefaultsKey(
        _ scenario: CoreLoopBuild2ValidationScenario
    ) -> String {
        "marune.core-loop.build2.qa.\(scenario.rawValue).session"
    }
}

enum CoreLoopBuild2ValidationEnvironmentError: Error, Equatable {
    case invalidSessionID
}

enum CoreLoopBuild2ValidationError: Error, Equatable {
    case invalidValidationEnvironment
    case duplicateSeed(String)
    case missingSeed(String)
    case proposalUnavailable(UUID)
    case applyDidNotCreateExactBlock(UUID)
}

#if MARUNE_CONTROLLED_VALIDATION
struct CoreLoopBuild2ControlledValidationView: View {
    @State private var selectedScenario: CoreLoopBuild2ValidationScenario?

    var body: some View {
        List(CoreLoopBuild2ValidationScenario.allCases) { scenario in
            Button(scenario.title) {
                selectedScenario = scenario
            }
            .accessibilityIdentifier("coreLoopBuild2QA.openScenario.\(scenario.rawValue)")
        }
        .navigationTitle("Core Loop Build 2 QA")
        .accessibilityIdentifier("coreLoopBuild2QA.scenarioList")
        .fullScreenCover(item: $selectedScenario) { scenario in
            CoreLoopBuild2ControlledScenarioView(
                scenario: scenario,
                onExit: { selectedScenario = nil }
            )
        }
    }
}

private extension CoreLoopBuild2ValidationScenario {
    var title: String {
        switch self {
        case .journeyA: "A · 실행 사실과 75분 수선"
        case .journeyB: "B · 새 Reality와 계획 조정"
        }
    }
}

private struct CoreLoopBuild2ControlledScenarioView: View {
    let scenario: CoreLoopBuild2ValidationScenario
    let onExit: () -> Void

    @State private var sessionID: String

    init(
        scenario: CoreLoopBuild2ValidationScenario,
        onExit: @escaping () -> Void
    ) {
        self.scenario = scenario
        self.onExit = onExit
        _sessionID = State(initialValue: CoreLoopBuild2ValidationEnvironment
            .activeSessionID(scenario: scenario))
    }

    var body: some View {
        CoreLoopBuild2PersistentStoreView(
            scenario: scenario,
            sessionID: sessionID,
            onExit: onExit,
            onReset: {
                sessionID = CoreLoopBuild2ValidationEnvironment.rotateSession(
                    scenario: scenario
                )
            }
        )
        .id(sessionID)
    }
}

private struct CoreLoopBuild2PersistentStoreView: View {
    let scenario: CoreLoopBuild2ValidationScenario
    let sessionID: String
    let onExit: () -> Void
    let onReset: () -> Void

    @State private var runtimeResult: Result<CoreLoopBuild2ValidationRuntime, Error>?

    var body: some View {
        Group {
            if let runtimeResult {
                switch runtimeResult {
                case .success(let runtime):
                    PlanningInteractionCoreHost(
                        persistence: runtime.persistence,
                        planningDataSource: runtime.planningDataSource,
                        calendar: CoreLoopBuild2ValidationFixture.calendar,
                        now: runtime.now
                    )
                    .modelContainer(runtime.persistence.container)
                    .environment(\.calendar, CoreLoopBuild2ValidationFixture.calendar)
                    .overlay(alignment: .top) {
                        validationBar
                            .padding(.top, 56)
                    }
                case .failure(let error):
                    ContentUnavailableView(
                        "Core Loop Build 2 QA 준비 실패",
                        systemImage: "exclamationmark.triangle",
                        description: Text(String(describing: error))
                    )
                    .accessibilityIdentifier("coreLoopBuild2QA.failure")
                }
            } else {
                ProgressView("시나리오 준비 중…")
                    .task { await openRuntime() }
            }
        }
    }

    private var validationBar: some View {
        VStack(spacing: 6) {
            Label(
                "Core Loop Build 2 QA \(scenario.rawValue.uppercased())",
                systemImage: "checkmark.shield"
            )
            .font(.caption.bold())
            HStack(spacing: 8) {
                Button("시나리오 목록", action: onExit)
                    .font(.caption.bold())
                    .accessibilityIdentifier("coreLoopBuild2QA.exitScenario")
                Button("시나리오 초기화", action: onReset)
                    .font(.caption.bold())
                    .accessibilityIdentifier("coreLoopBuild2QA.resetScenario")
                Spacer()
                Text("Synthetic · on-disk · clock 고정")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("coreLoopBuild2QA.isolationFact")
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    @MainActor
    private func openRuntime() async {
        do {
            guard Phase8CValidationEnvironment.mayExposePlanningInteractionQA(
                bundleIdentifier: Bundle.main.bundleIdentifier,
                isDebugBuild: true
            ) else {
                throw CoreLoopBuild2ValidationError.invalidValidationEnvironment
            }
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let url = try CoreLoopBuild2ValidationEnvironment.storeURL(
                applicationSupportRoot: support,
                scenario: scenario,
                sessionID: sessionID
            )
            runtimeResult = .success(try await CoreLoopBuild2ValidationFixture.open(
                scenario: scenario,
                storeURL: url
            ))
        } catch {
            runtimeResult = .failure(error)
        }
    }
}
#endif
#endif
