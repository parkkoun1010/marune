import Foundation
import SwiftData
import Testing
@testable import Marune

/// The classification against a real in-memory store: where a new Project starts, which Projects
/// each reader of status and pace takes, and the weekly order. Every reader has to agree with
/// `ProjectClassification`, so each test runs over all fifteen stored pairs.
@MainActor
@Suite("Project classification in the store")
struct ProjectClassificationStoreTests {
    private let now = Phase6BTestSupport.now
    private let horizon = Phase6BTestSupport.horizon
    private let calendar = Phase6BTestSupport.calendar()

    /// One Project per stored pair, each with one 60-minute step and a deadline inside the horizon.
    private struct World {
        struct Entry {
            let status: ProjectStatus
            let pace: PaceState
            let projectID: UUID
            let stepID: UUID

            var classification: ProjectClassification {
                ProjectClassification(status: status, pace: pace)
            }
        }

        let persistence: PersistenceController
        let areaID: UUID
        let entries: [Entry]
    }

    private func makeWorld(now: Date) throws -> World {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        var entries: [World.Entry] = []
        var order = 0
        for status in ProjectStatus.allCases {
            for pace in PaceState.allCases {
                let project = Project(
                    title: "\(status.rawValue) \(pace.rawValue)",
                    deadline: horizon.end,
                    status: status,
                    paceState: pace,
                    sortOrder: order,
                    lifeArea: area,
                    createdAt: now
                )
                let step = ProjectStep(
                    title: "할 일 \(order)",
                    estimatedMinutes: 60,
                    project: project,
                    createdAt: now
                )
                context.insert(project)
                context.insert(step)
                entries.append(World.Entry(
                    status: status, pace: pace, projectID: project.id, stepID: step.id
                ))
                order += 1
            }
        }
        try context.save()
        return World(persistence: persistence, areaID: area.id, entries: entries)
    }

    // MARK: where a new project starts

    @Test("a Project made without saying what it is starts as 유지, in the service and in the editor")
    func newProjectsStartAsMaintenance() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)

        // The service, with nothing said.
        let service = ProjectService(context: context, owner: persistence.planningOwner)
        let made = try await service.createProject(title: "서비스로 만듦", lifeArea: area)
        #expect(made.status == .active)
        #expect(made.paceState == .maintenance)
        #expect(made.classification == .maintenance)

        // The editor of the list's +, saved as it opens.
        let viewModel = ProjectListViewModel(context: context, owner: persistence.planningOwner)
        let draft = ProjectEditorDraft(title: "편집기로 만듦", lifeAreaID: area.id)
        #expect(await viewModel.createProject(from: draft))
        let edited = try #require(viewModel.activeProjects.first { $0.title == "편집기로 만듦" })
        #expect(edited.status == .active)
        #expect(edited.paceState == .maintenance)
        #expect(edited.classification == .maintenance)
    }

    @Test("a Project the first run makes starts as 유지 too")
    func firstRunProjectsStartAsMaintenance() async throws {
        let persistence = try PersistenceController.preview()
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "career", name: "커리어", symbolName: "briefcase")],
            projects: [FirstRunProjectDraft(
                id: "project", title: "포트폴리오 완성", areaDraftID: "career", existingAreaID: nil
            )]
        )
        _ = try await persistence.planningOwner.confirmFirstRunLifeStructure(draft, at: now)

        let projects = try ModelContext(persistence.container).fetch(FetchDescriptor<Project>())
        #expect(projects.count == 1)
        #expect(projects.first?.status == .active)
        #expect(projects.first?.paceState == .maintenance)
        #expect(projects.first?.classification == .maintenance)
    }

    @Test("the editor writes each classification into the stored fields, and an unrelated save changes none")
    func editorWritesAndKeeps() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = ProjectListViewModel(context: context, owner: persistence.planningOwner)

        // 집중, 유지, 보류, and 완료 made in the editor.
        let expected: [ProjectClassification: (ProjectStatus, PaceState)] = [
            .focus: (.active, .frontline),
            .maintenance: (.active, .maintenance),
            .onHold: (.paused, .maintenance),
            .completed: (.completed, .maintenance),
        ]
        for classification in ProjectClassification.allCases {
            let draft = ProjectEditorDraft(
                title: "\(classification)", classification: classification, lifeAreaID: area.id
            )
            #expect(await viewModel.createProject(from: draft), "\(classification)")
            let project = try #require(viewModel.activeProjects.first { $0.title == "\(classification)" })
            let (status, pace) = try #require(expected[classification])
            #expect(project.status == status && project.paceState == pace, "\(classification)")
        }

        // An old 예정 project, saved with a new title and nothing else changed, stays 예정.
        let legacy = Project(
            title: "옛 예정", status: .planned, paceState: .frontline, lifeArea: area, createdAt: now
        )
        context.insert(legacy)
        try context.save()
        _ = viewModel.refresh()
        let stored = try #require(viewModel.activeProjects.first { $0.id == legacy.id })
        var draft = ProjectEditorDraft(project: stored)
        #expect(draft.classification == .onHold)
        draft.title = "고친 이름"
        #expect(await viewModel.updateProject(stored, from: draft))
        let after = try #require(viewModel.activeProjects.first { $0.id == legacy.id })
        #expect(after.title == "고친 이름")
        #expect(after.status == .planned)
        #expect(after.paceState == .frontline)
    }

    // MARK: the list

    @Test("the list opens on 집중 and 유지 with the nearest deadline first, and 보류 and 완료 apart")
    func listOfRealProjects() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = ProjectListViewModel(context: context, owner: persistence.planningOwner)
        func make(_ title: String, _ classification: ProjectClassification, deadline: Date? = nil) async throws {
            let draft = ProjectEditorDraft(
                title: title, usesDeadline: deadline != nil, deadline: deadline ?? now,
                classification: classification, lifeAreaID: area.id
            )
            #expect(await viewModel.createProject(from: draft), "\(title)")
        }
        try await make("먼 유지", .maintenance, deadline: horizon.end.addingTimeInterval(10 * 86_400))
        try await make("가까운 집중", .focus, deadline: horizon.end)
        try await make("마감 없는 유지", .maintenance)
        try await make("마감 없는 집중", .focus)
        try await make("보류", .onHold, deadline: now)
        try await make("완료", .completed, deadline: now)

        #expect(viewModel.weeklyPlanProjects(calendar: calendar).map(\.title) == [
            "가까운 집중", "먼 유지", "마감 없는 집중", "마감 없는 유지",
        ])
        #expect(viewModel.projects(classifiedAs: .onHold).map(\.title) == ["보류"])
        #expect(viewModel.projects(classifiedAs: .completed).map(\.title) == ["완료"])
    }

    @Test("a move trades places with the other project of the same classification and leaves a 보류 project of that pace in place")
    func movingKeepsTheRestOfThePace() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let service = ProjectService(context: context, owner: persistence.planningOwner)
        let viewModel = ProjectListViewModel(context: context, owner: persistence.planningOwner)
        // One pace, in its order: 집중 A, 보류 C (it kept the pace it had), 집중 B.
        _ = try await service.createProject(title: "A", status: .active, paceState: .frontline, lifeArea: area)
        _ = try await service.createProject(title: "C", status: .paused, paceState: .frontline, lifeArea: area)
        _ = try await service.createProject(title: "B", status: .active, paceState: .frontline, lifeArea: area)
        _ = viewModel.refresh()
        #expect(viewModel.projects(classifiedAs: .focus).map(\.title) == ["A", "B"])

        let b = try #require(viewModel.projects(classifiedAs: .focus).last)
        await viewModel.moveProject(b, by: -1)
        #expect(viewModel.alert == nil)
        #expect(viewModel.projects(in: .frontline).map(\.title) == ["B", "C", "A"])
        #expect(viewModel.projects(classifiedAs: .focus).map(\.title) == ["B", "A"])
        #expect(viewModel.projects(in: .frontline).map(\.sortOrder) == [0, 1, 2])

        // The first one cannot go further up, and nothing changes or fails.
        let first = try #require(viewModel.projects(classifiedAs: .focus).first)
        await viewModel.moveProject(first, by: -1)
        #expect(viewModel.alert == nil)
        #expect(viewModel.projects(in: .frontline).map(\.title) == ["B", "C", "A"])

        // Down again puts them back.
        await viewModel.moveProject(first, by: 1)
        #expect(viewModel.projects(in: .frontline).map(\.title) == ["A", "C", "B"])
    }

    // MARK: what each reader takes

    @Test("the planning snapshot reads 집중 and 유지 only, and a request adds the one project it names unless it is 완료")
    func snapshotAgreesWithTheClassification() async throws {
        let world = try makeWorld(now: now)
        let owner = world.persistence.planningOwner
        let service = PlanningSnapshotService(sourceReader: owner, calendar: calendar)

        let weekly = Set(world.entries.filter { $0.classification.isInWeeklyPlan }.map(\.projectID))
        #expect(weekly.count == 2)
        let plain = try await service.makeSnapshot(now: now, horizon: horizon)
        #expect(Set(plain.projects.map(\.id)) == weekly)
        #expect(plain.projects.allSatisfy { $0.classification.isInWeeklyPlan })

        for entry in world.entries {
            let period = try PlanningTimeInterval(
                start: now.addingTimeInterval(3_600), end: now.addingTimeInterval(5 * 3_600)
            )
            let request = try WorkItemPlanningRequest(
                source: .projectStep(
                    workItemID: entry.stepID, projectID: entry.projectID, lifeAreaID: world.areaID
                ),
                requestedDuration: PlanningDuration(minutes: 60),
                selectedPeriod: period
            )
            // A request reads the span of its own period, as the planning request does.
            let snapshot = try await service.makeSnapshot(
                now: now,
                horizon: DateInterval(start: min(now, period.start), end: period.end),
                workItemRequest: request
            )
            let expected = entry.classification.isOpen ? weekly.union([entry.projectID]) : weekly
            #expect(
                Set(snapshot.projects.map(\.id)) == expected,
                "\(entry.status) \(entry.pace) is \(entry.classification)"
            )
        }
    }

    @Test("the plain planning read takes 집중 and 유지 only")
    func planningRealityAgreesWithTheClassification() async throws {
        let world = try makeWorld(now: now)
        let reality = try await world.persistence.planningOwner.fetchPlanningReality(
            query: PlanningRealityQuery(referenceNow: now, calendar: calendar)
        )
        let weekly = Set(world.entries.filter { $0.classification.isInWeeklyPlan }.map(\.projectID))
        #expect(Set(reality.projects.map(\.id)) == weekly)
    }

    @Test("an Iru intent can name a Project only while the weekly plan reads it, for all fifteen stored pairs")
    func intentsAgreeWithTheClassification() async throws {
        for status in ProjectStatus.allCases {
            for pace in PaceState.allCases {
                let classification = ProjectClassification(status: status, pace: pace)
                let world = try singleProject((status: status, pace: pace))
                let source = CommitmentSource.project(projectID: world.projectID)
                let intent = try ConfirmedCommitmentIntent(
                    commitmentSource: source,
                    policy: CommitmentPolicy(
                        strength: .intended,
                        role: .maintain,
                        horizon: .until(horizon.end),
                        allocationTarget: .desired(.duration(try PlanningDuration(minutes: 120)))
                    ),
                    intentSource: .explicitPersistent,
                    scope: .persistent
                )
                let batch = try ConfirmedIntentMutationBatch(mutations: [.upsert(try ValidatedConfirmedIntent(
                    intent: intent, confirmationOrigin: .structuredUI, confirmedAt: now
                ))])
                let owner = world.persistence.planningOwner
                if classification.isInWeeklyPlan {
                    let result = try await owner.apply(batch: batch)
                    #expect(result.inserted == 1, "\(status) \(pace)")
                } else {
                    await #expect(throws: ConfirmedIntentStoreError.sourceUnavailable(source)) {
                        _ = try await owner.apply(batch: batch)
                    }
                }
            }
        }
    }

    private func singleProject(
        _ stored: (status: ProjectStatus, pace: PaceState)
    ) throws -> (persistence: PersistenceController, projectID: UUID) {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let project = Project(
            title: "하나", deadline: horizon.end, status: stored.status, paceState: stored.pace,
            lifeArea: area, createdAt: now
        )
        context.insert(project)
        context.insert(ProjectStep(title: "할 일", estimatedMinutes: 60, project: project, createdAt: now))
        try context.save()
        return (persistence, project.id)
    }

    // MARK: the weekly plan

    @Test("the weekly plan takes the items of 집중 and 유지, 집중 first, and nothing of 보류 or 완료")
    func weeklyPlanTakesOnlyFocusAndMaintenance() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = ProjectListViewModel(context: context, owner: persistence.planningOwner)
        let service = ProjectService(context: context, owner: persistence.planningOwner)

        // 유지 is made before 집중, so the order of making cannot be what puts 집중 first.
        var stepIDs: [ProjectClassification: UUID] = [:]
        for classification in [ProjectClassification.maintenance, .focus, .onHold, .completed] {
            let draft = ProjectEditorDraft(
                title: "\(classification)",
                usesDeadline: true,
                deadline: horizon.end,
                classification: classification,
                lifeAreaID: area.id
            )
            #expect(await viewModel.createProject(from: draft), "\(classification)")
            let project = try #require(viewModel.activeProjects.first { $0.title == "\(classification)" })
            let step = try await service.createStep(
                in: project, title: "\(classification) 할 일", estimatedMinutes: 60
            )
            stepIDs[classification] = step.id
        }

        // The context the weekly plan is made from: the same two items, with 집중 a focus.
        let built = try await PlanningContextBuilder(
            sourceReader: persistence.planningOwner, calendar: calendar
        ).build(request: PlanningRequest(
            now: now, horizon: horizon, capacityAuthority: .userRequestedCandidateTime
        ))
        let graphSteps = Set(built.context.workGraph.items.compactMap { item -> UUID? in
            guard case .projectStep(_, let stepID) = item.source else { return nil }
            return stepID
        })
        #expect(graphSteps == [stepIDs[.focus]!, stepIDs[.maintenance]!])
        let roles = Dictionary(uniqueKeysWithValues: built.context.commitments.compactMap {
            commitment -> (UUID, CommitmentRole)? in
            guard case .project(let projectID) = commitment.source else { return nil }
            return (projectID, commitment.policy.role)
        })
        let byTitle = Dictionary(uniqueKeysWithValues: viewModel.activeProjects.map { ($0.title, $0.id) })
        #expect(roles[byTitle["focus"]!] == .focus)
        #expect(roles[byTitle["maintenance"]!] == .maintain)
        #expect(roles[byTitle["onHold"]!] == nil)
        #expect(roles[byTitle["completed"]!] == nil)
    }

    // MARK: the levels of 관리 (step 1 S6)

    @Test("the editor makes a project at each of the six, stores 반드시 and 여유 as a row, and planning and the weekly list read that level")
    func theEditorSavesTheSixLevels() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let viewModel = ProjectListViewModel(context: context, owner: persistence.planningOwner)
        let service = ProjectService(context: context, owner: persistence.planningOwner)

        let expected: [ProjectLevel: (ProjectStatus, PaceState, CommitmentPolicy?)] = [
            .required: (.active, .frontline, CommitmentPolicy(
                strength: .required, role: .focus, horizon: .weekly, allocationTarget: .none
            )),
            .focus: (.active, .frontline, nil),
            .maintenance: (.active, .maintenance, nil),
            .optional: (.active, .maintenance, CommitmentPolicy(
                strength: .optional, role: .maintain, horizon: .weekly, allocationTarget: .none
            )),
            .onHold: (.paused, .maintenance, nil),
            .completed: (.completed, .maintenance, nil),
        ]
        var ids: [ProjectLevel: UUID] = [:]
        for level in ProjectLevel.allCases {
            var draft = ProjectEditorDraft(
                title: "\(level)", usesDeadline: true, deadline: horizon.end, lifeAreaID: area.id
            )
            draft.level = level
            #expect(await viewModel.createProject(from: draft, at: now), "\(level)")
            let project = try #require(viewModel.activeProjects.first { $0.title == "\(level)" })
            ids[level] = project.id
            _ = try await service.createStep(in: project, title: "\(level) 할 일", estimatedMinutes: 60)
            let (status, pace, policy) = try #require(expected[level])
            #expect(project.status == status, "\(level)")
            #expect(project.paceState == pace, "\(level)")
            #expect(
                try await storedDefaultRow(of: .project(projectID: project.id), in: persistence)?.policy == policy,
                "\(level)"
            )
            #expect(viewModel.level(of: project) == level, "\(level)")
            #expect(viewModel.draft(for: project).level == level, "The editor opens on \(level)")
        }

        // Planning reads the level: a project's tasks share its commitment.
        let built = try await PlanningContextBuilder(
            sourceReader: persistence.planningOwner, calendar: calendar
        ).build(request: PlanningRequest(
            now: now, horizon: horizon, capacityAuthority: .userRequestedCandidateTime
        ))
        let policies = Dictionary(built.context.commitments.compactMap {
            commitment -> (UUID, CommitmentLevelPolicy)? in
            guard case .project(let projectID) = commitment.source else { return nil }
            return (projectID, CommitmentLevelPolicy(strength: commitment.policy.strength, role: commitment.policy.role))
        }) { first, _ in first }
        for level in ProjectLevel.allCases {
            let id = try #require(ids[level])
            #expect(policies[id] == level.planningLevel?.commitment, "\(level) plans at its level")
        }

        // The weekly list starts each project from the same level.
        let week = PlanningWeek(calendar: calendar).overridePeriod(now: now)
        let list = try WeeklyPlanListBuilder(calendar: calendar).build(
            try await persistence.planningOwner.weeklyPlanListSource(now: now, week: week)
        )
        for level in ProjectLevel.allCases {
            let row = list.row("\(level)")
            if level == .completed {
                #expect(row == nil, "A 완료 project is not in the list")
            } else {
                #expect(row?.defaultLevel == level.planningLevel, "\(level)")
                #expect(row?.isThisWeekOnly == false, "\(level)")
            }
        }
    }

    /// Step 1 S6, the 보류-project routine: a routine resting with its project keeps its level as it is
    /// stored. The store refuses to change it, as it already refused a row for such a routine, so the
    /// editor locks it (`RoutineListViewModel.levelIsLocked`).
    @Test("a routine of a 보류, 완료, or archived project keeps its level as stored: the store refuses a change and writes nothing, and its other fields still save")
    func aRoutineOfARestingProjectKeepsItsLevel() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let owner = persistence.planningOwner
        let later = now.addingTimeInterval(3_600)
        func projectValues(_ status: ProjectStatus) -> ProjectWriteValues {
            ProjectWriteValues(
                title: "동아리", notes: nil, outcome: nil, completionCriteria: nil, deadline: nil,
                status: status, paceState: .frontline, lifeAreaID: area.id, activityCategoryID: nil
            )
        }
        func routineValues(
            _ title: String, target: Int = 3, project: UUID?, pace: PaceState = .frontline
        ) -> RoutineWriteValues {
            RoutineWriteValues(
                title: title, notes: nil, paceState: pace, normalMinutes: 60, reducedMinutes: 60,
                minimumMinutes: 60, targetOccurrencesPerWeek: target, lifeAreaID: area.id,
                activityCategoryID: nil, projectID: project
            )
        }
        func storedRoutine(_ id: UUID) throws -> Routine {
            try #require(try ModelContext(persistence.container).fetch(FetchDescriptor<Routine>()).first { $0.id == id })
        }
        func trustCount() throws -> Int {
            try ModelContext(persistence.container).fetchCount(FetchDescriptor<PlanningTrustEvent>())
        }

        let club = try await owner.createProject(values: projectValues(.active), at: now).id
        let band = try await owner.createRoutine(
            values: routineValues("밴드 연습", project: club),
            planningDefault: PlanningDefaultValues(level: .required),
            at: now
        ).id
        let source = CommitmentSource.routine(routineID: band)
        let row = try #require(try await storedDefaultRow(of: source, in: persistence))
        #expect(row.policy.strength == .required, "While the project is 집중 the row is stored")

        let rests: [(String, () async throws -> Void)] = [
            ("보류", { _ = try await owner.updateProject(id: club, values: projectValues(.paused), at: now) }),
            ("완료", { _ = try await owner.updateProject(id: club, values: projectValues(.completed), at: now) }),
            ("보관", {
                _ = try await owner.updateProject(id: club, values: projectValues(.active), at: now)
                _ = try await owner.archiveProject(id: club, at: now)
            }),
        ]
        for (name, rest) in rests {
            try await rest()
            let before = try storedRoutine(band)
            let trust = try trustCount()
            for level in PlanningLevel.allCases {
                await #expect(throws: ConfirmedIntentStoreError.sourceUnavailable(source), "\(name) \(level)") {
                    _ = try await owner.updatePlanningDefault(
                        source: source, level: level, amount: 3, minimum: nil, at: later
                    )
                }
            }
            await #expect(throws: ConfirmedIntentStoreError.sourceUnavailable(source), "\(name)") {
                _ = try await owner.updateRoutine(
                    id: band,
                    values: routineValues("바뀐 이름", project: club),
                    planningDefault: PlanningDefaultValues(level: .focus),
                    at: later
                )
            }
            let after = try storedRoutine(band)
            #expect(after.title == before.title, "\(name)")
            #expect(after.paceState == before.paceState, "\(name)")
            #expect(after.updatedAt == before.updatedAt, "\(name)")
            #expect(try await storedDefaultRow(of: source, in: persistence) == row, "\(name)")
            #expect(try trustCount() == trust, "\(name)")
        }

        // Its other fields still save, and the default stays as stored.
        _ = try await owner.updateRoutine(id: band, values: routineValues("밴드 합주", target: 5, project: club), at: later)
        #expect(try storedRoutine(band).title == "밴드 합주")
        #expect(try storedRoutine(band).targetOccurrencesPerWeek == 5)
        #expect(try await storedDefaultRow(of: source, in: persistence) == row)

        // Unlinked, the same save stores its level.
        _ = try await owner.updateRoutine(
            id: band,
            values: routineValues("밴드 합주", target: 5, project: nil, pace: .maintenance),
            planningDefault: PlanningDefaultValues(level: .optional),
            at: later
        )
        #expect(try await storedDefaultRow(of: source, in: persistence)?.policy == CommitmentPolicy(
            strength: .optional, role: .maintain, horizon: .weekly, allocationTarget: .desired(try .occurrences(5))
        ))
    }

    @Test("an item of a 보류 Project reaches the plan only through the request that names it")
    func onHoldItemIsPlannedOnlyByARequest() async throws {
        let world = try makeWorld(now: now)
        let builder = PlanningContextBuilder(
            sourceReader: world.persistence.planningOwner, calendar: calendar
        )
        for entry in world.entries where entry.classification == .onHold {
            let plain = try await builder.build(request: PlanningRequest(
                now: now, horizon: horizon, capacityAuthority: .userRequestedCandidateTime
            ))
            let plainSteps = Set(plain.context.workGraph.items.compactMap { item -> UUID? in
                guard case .projectStep(_, let stepID) = item.source else { return nil }
                return stepID
            })
            #expect(!plainSteps.contains(entry.stepID), "\(entry.status) \(entry.pace)")

            let request = try WorkItemPlanningRequest(
                source: .projectStep(
                    workItemID: entry.stepID, projectID: entry.projectID, lifeAreaID: world.areaID
                ),
                requestedDuration: PlanningDuration(minutes: 60),
                selectedPeriod: PlanningTimeInterval(
                    start: now.addingTimeInterval(3_600), end: now.addingTimeInterval(5 * 3_600)
                )
            )
            let requested = try await builder.build(request: PlanningRequest(
                now: now, horizon: horizon, capacityAuthority: .userRequestedCandidateTime,
                workItemRequest: request
            ))
            let requestedSteps = Set(requested.context.workGraph.items.compactMap { item -> UUID? in
                guard case .projectStep(_, let stepID) = item.source else { return nil }
                return stepID
            })
            // The named item is in, and no other item of that project came in with it.
            #expect(requestedSteps.contains(entry.stepID), "\(entry.status) \(entry.pace)")
            let sameProject = world.entries.filter { $0.projectID == entry.projectID }.map(\.stepID)
            #expect(Set(sameProject).isSubset(of: requestedSteps))
        }
    }
}
