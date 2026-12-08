import Foundation
import SwiftData
import Testing
import XCTest
@testable import Marune

@MainActor
final class StandaloneWorkItemManagementReaderTests: XCTestCase {
    func testActorCommittedStandaloneItemAndBlockAreImmediatelyReadable() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "StandaloneManagement-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let scenario = PlanningInteractionQAScenario.a
        let persistence = try PersistenceController(
            store: .onDisk(root.appendingPathComponent("Marune.store")),
            currentTimeProvider: { scenario.referenceNow }
        )
        let seed = try await PlanningInteractionQA.prepare(
            scenario: scenario,
            persistence: persistence
        )

        _ = try persistence.container.mainContext.fetch(FetchDescriptor<WorkItem>())
        let target = try await PlanningInteractionQA.createTargetForTesting(
            scenario: scenario,
            seed: seed,
            persistence: persistence
        )
        let session = PlanningInteractionSession(
            planningDataSource: PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: PlanningInteractionQA.calendar,
                currentTimeProvider: { scenario.referenceNow }
            ),
            calendar: PlanningInteractionQA.calendar,
            now: { scenario.referenceNow }
        )
        session.begin(target: target)
        session.setRequestedMinutes(120)
        session.setSelectedStartDate(scenario.referenceNow)
        session.setSelectedEndDate(scenario.referenceNow)
        session.requestProposal()
        await session.waitForCurrentOperation()
        XCTAssertNotNil(session.generated?.proposal)
        session.approve()
        await session.waitForCurrentOperation()
        XCTAssertEqual(session.phase, .applied)

        let reader = StandaloneWorkItemManagementReader(container: persistence.container)
        let rows = try reader.rows()
        XCTAssertEqual(rows.map(\.id), [target.workItemID])
        XCTAssertEqual(rows.first?.title, scenario.targetTitle)

        let detail = try reader.detail(for: target.workItemID, now: scenario.referenceNow)
        XCTAssertEqual(detail?.planningTarget, target)
        XCTAssertEqual(detail?.futureBlocks.count, 1)
        XCTAssertEqual(detail?.futureBlocks.first?.workItemID, target.workItemID)
        XCTAssertEqual(detail?.futureBlocks.first?.title, scenario.targetTitle)
    }
}

@Suite("Planning Interaction real pipeline")
@MainActor
struct PlanningInteractionPipelineTests {
    @Test("Repair keeps its exact unused amount and general replanning starts fresh")
    func repairRequestIsExactWhileGeneralReplanIsFresh() throws {
        let fixedNow = date(year: 2026, month: 9, day: 5, hour: 9)
        let target = PlanningInteractionTarget(
            workItemID: UUID(),
            projectID: nil,
            lifeAreaID: UUID(),
            title: "수리 대상",
            areaName: "창작"
        )
        let session = PlanningInteractionSession(
            operations: PlanningInteractionSessionOperations(
                generate: { _ in throw PlanningError.invalidRequest },
                apply: { _, _ in throw PlanningError.invalidRequest }
            ),
            calendar: calendar,
            now: { fixedNow }
        )
        let blockID = UUID()

        session.beginRepair(
            target: target,
            scheduledBlockID: blockID,
            unusedDuration: try PlanningDuration(minutes: 107)
        )
        session.setRequestedMinutes(60)
        session.setMode(.buffer)

        #expect(session.input.requestedMinutes == 107)
        #expect(session.input.mode == .completion)
        #expect(session.input.purpose == .repairUnusedScheduledTime(scheduledBlockID: blockID))
        #expect(PlanningInteractionDirectInputPolicy.minutePickerOptions(
            requestedMinutes: session.input.requestedMinutes
        ).contains(47))

        session.begin(target: target)

        #expect(session.input.purpose == .general)
        #expect(session.input.hasSelectedAmount == false)
        #expect(session.input.amountSource == nil)
    }

    @Test("creation, review, exact approval and refresh use one owner and clock")
    func realStorePipelineUsesOneOwnerAndClock() async throws {
        let fixedNow = date(year: 2026, month: 9, day: 5, hour: 9)
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        let configuration = ModelConfiguration(
            "PlanningInteractionPipeline",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(
            for: schema,
            configurations: [configuration]
        )
        let context = container.mainContext
        context.autosaveEnabled = false
        let area = LifeArea(name: "창작", createdAt: fixedNow)
        context.insert(area)
        try context.save()

        let owner = ScheduleStoreActor(
            modelContainer: container,
            currentTimeProvider: { fixedNow }
        )
        let receipt = try await owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "데모 편곡 정리",
                notes: nil,
                status: .notStarted,
                estimatedMinutes: nil,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: area.id)
            ),
            // A minute before the clock that applies its block, or it reads as an 일정 (2026-11-23).
            at: fixedNow.addingTimeInterval(-60)
        )

        let session = PlanningInteractionSession(
            planningDataSource: PlanningCommandDataSource(
                store: owner,
                calendar: calendar
            ),
            calendar: calendar,
            now: { fixedNow }
        )
        session.begin(target: PlanningInteractionTarget(
            workItemID: receipt.id,
            projectID: nil,
            lifeAreaID: area.id,
            title: "데모 편곡 정리",
            areaName: area.name
        ))
        session.setRequestedMinutes(120)
        session.setSelectedStartDate(fixedNow)
        session.setSelectedEndDate(fixedNow)

        session.requestProposal()
        await session.waitForCurrentOperation()
        let proposal = try #require(session.generated?.proposal)
        let candidate = try #require(proposal.scheduleCandidates.first)
        #expect(session.phase == .proposal)
        #expect(candidate.interval.end.timeIntervalSince(candidate.interval.start) == 7_200)

        session.approve()
        await session.waitForCurrentOperation()

        guard case .applied = session.phase else {
            Issue.record("Expected the exact reviewed proposal to apply")
            return
        }
        #expect(session.refreshRevision == 1)
        #expect(session.selectedProposalDate == candidate.interval.start)
        let verification = ModelContext(container)
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        let stored = try #require(blocks.first { $0.semanticWorkItemID == receipt.id })
        #expect(stored.plannedStart == candidate.interval.start)
        #expect(stored.plannedEnd == candidate.interval.end)
        let workItem = try #require(
            try verification.fetch(FetchDescriptor<WorkItem>())
                .first { $0.id == receipt.id }
        )
        #expect(workItem.estimatedMinutes == nil)
    }

    @Test("a block planned for a task carries the task's 세부 카테고리")
    func plannedTaskBlockCarriesTheSubcategory() async throws {
        let fixedNow = date(year: 2026, month: 9, day: 5, hour: 9)
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        let configuration = ModelConfiguration(
            "PlanningInteractionSubcategory",
            schema: schema,
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        let container = try ModelContainer(for: schema, configurations: [configuration])
        let context = container.mainContext
        context.autosaveEnabled = false
        let area = LifeArea(name: "창작", createdAt: fixedNow)
        let composing = ActivityCategory(name: "작곡", lifeArea: area, createdAt: fixedNow)
        context.insert(area)
        context.insert(composing)
        try context.save()

        let owner = ScheduleStoreActor(modelContainer: container, currentTimeProvider: { fixedNow })
        let receipt = try await owner.createWorkItem(
            values: WorkItemWriteValues(
                title: "데모 편곡 정리", notes: nil, status: .notStarted, estimatedMinutes: nil,
                isCritical: false, deadline: .none, placement: .standalone(lifeAreaID: area.id)
            ),
            standaloneActivityCategoryID: composing.id,
            // A minute before the clock that applies its block, or it reads as an 일정 (2026-11-23).
            at: fixedNow.addingTimeInterval(-60)
        )
        let session = PlanningInteractionSession(
            planningDataSource: PlanningCommandDataSource(store: owner, calendar: calendar),
            calendar: calendar,
            now: { fixedNow }
        )
        session.begin(target: PlanningInteractionTarget(
            workItemID: receipt.id, projectID: nil, lifeAreaID: area.id,
            title: "데모 편곡 정리", areaName: area.name
        ))
        session.setRequestedMinutes(60)
        session.setSelectedStartDate(fixedNow)
        session.setSelectedEndDate(fixedNow)
        session.requestProposal()
        await session.waitForCurrentOperation()
        _ = try #require(session.generated?.proposal)
        session.approve()
        await session.waitForCurrentOperation()
        guard case .applied = session.phase else {
            Issue.record("Expected the reviewed proposal to apply")
            return
        }

        let blocks = try ModelContext(container).fetch(FetchDescriptor<ScheduledBlock>())
        let planned = try #require(blocks.first { $0.semanticWorkItemID == receipt.id })
        #expect(planned.activityCategory?.id == composing.id)
        #expect(planned.lifeArea?.id == area.id)
    }

    @Test("Physical QA A and B use actual planning and B writes only the requested target")
    func physicalQAScenariosAAndBUseActualPipeline() async throws {
        for scenario in [PlanningInteractionQAScenario.a, .b] {
            let persistence = try PersistenceController.preview(
                currentTimeProvider: { scenario.referenceNow }
            )
            let seed = try await PlanningInteractionQA.prepare(
                scenario: scenario,
                persistence: persistence
            )
            let target = try await PlanningInteractionQA.createTargetForTesting(
                scenario: scenario,
                seed: seed,
                persistence: persistence
            )
            let session = PlanningInteractionSession(
                planningDataSource: PlanningCommandDataSource(
                    store: persistence.planningOwner,
                    calendar: PlanningInteractionQA.calendar,
                    currentTimeProvider: { scenario.referenceNow }
                ),
                calendar: PlanningInteractionQA.calendar,
                now: { scenario.referenceNow }
            )
            session.begin(target: target)
            session.setRequestedMinutes(120)
            session.setSelectedStartDate(scenario.referenceNow)
            session.setSelectedEndDate(scenario.referenceNow)
            session.requestProposal()
            await session.waitForCurrentOperation()

            let proposal = try #require(session.generated?.proposal)
            #expect(proposal.scheduleCandidates.count == 1)
            #expect(proposal.scheduleCandidates.first?.interval.durationMinutes == 120)
            let targetStart = try #require(proposal.scheduleCandidates.first?.interval.start)
            let targetStartComponents = PlanningInteractionQA.calendar.dateComponents(
                [.hour, .minute],
                from: targetStart
            )
            #expect(targetStartComponents.hour == 20)
            #expect(targetStartComponents.minute == 0)
            #expect(proposal.existingBlockChanges.isEmpty)
            #expect(proposal.existingBlockCancellations.isEmpty)
            #expect(proposal.scheduleCandidates.first?.workItemID.rawValue.contains(
                target.workItemID.uuidString.lowercased()
            ) == true)
            if scenario == .b {
                let witness = try #require(proposal.requestFeasibilityWitness)
                #expect(witness.placement.scheduleCandidates.count == 2)
                #expect(witness.placement.scheduleCandidates
                    .map(\.interval.durationMinutes).sorted() == [60, 120])
                #expect(Int(scenario.period.end.timeIntervalSince(
                    scenario.referenceNow
                ) / 60) == 241)
            }

            session.approve()
            await session.waitForCurrentOperation()
            #expect(session.phase == .applied)
            let status = try PlanningInteractionQA.inspect(
                scenario: scenario,
                seed: seed,
                targetID: target.workItemID,
                persistence: persistence
            )
            #expect(status.totalScheduledBlockCount == 1)
            #expect(status.nonTargetScheduledBlockCount == 0)
            #expect(status.targetIdentityFound)
            #expect(status.targetSourceLinked == true)
            #expect(status.targetEstimatedMinutes == nil)
            #expect(status.targetIntentCount == 0)
            if scenario == .b {
                #expect(status.seededIntentSummary == "required · focus · none · nil")
            }
        }
    }

    @Test("Physical QA C asks before writing and keeps permanent values unchanged")
    func physicalQAScenarioCChoiceIsRequestScoped() async throws {
        let scenario = PlanningInteractionQAScenario.c
        let persistence = try PersistenceController.preview(
            currentTimeProvider: { scenario.referenceNow }
        )
        let seed = try await PlanningInteractionQA.prepare(
            scenario: scenario,
            persistence: persistence
        )
        let target = try await PlanningInteractionQA.createTargetForTesting(
            scenario: scenario,
            seed: seed,
            persistence: persistence
        )
        let session = PlanningInteractionSession(
            planningDataSource: PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: PlanningInteractionQA.calendar,
                currentTimeProvider: { scenario.referenceNow }
            ),
            calendar: PlanningInteractionQA.calendar,
            now: { scenario.referenceNow }
        )
        session.begin(target: target)
        session.setRequestedMinutes(120)
        session.setSelectedStartDate(scenario.referenceNow)
        session.setSelectedEndDate(scenario.referenceNow)
        #expect(Int(scenario.period.end.timeIntervalSince(scenario.referenceNow) / 60) == 181)
        session.requestProposal()
        await session.waitForCurrentOperation()

        #expect(session.phase == .choiceRequired)
        #expect(session.choiceConflictIDs?.count == 1)
        #expect(session.conflictPresentations.map(\.title) == ["QA 기존 독서 목표 C"])
        let before = try PlanningInteractionQA.inspect(
            scenario: scenario,
            seed: seed,
            targetID: target.workItemID,
            persistence: persistence
        )
        #expect(before.totalScheduledBlockCount == 0)
        #expect(before.targetEstimatedMinutes == nil)
        #expect(before.targetIntentCount == 0)
        #expect(before.seededIntentCount == 1)
        #expect(before.seededIntentSummary == "intended · maintain · desired · 120")

        session.selectPreferRequest()
        await session.waitForCurrentOperation()
        #expect(session.phase == .proposal)
        let chosenStart = try #require(
            session.generated?.proposal.scheduleCandidates.first?.interval.start
        )
        let chosenStartComponents = PlanningInteractionQA.calendar.dateComponents(
            [.hour, .minute],
            from: chosenStart
        )
        #expect(chosenStartComponents.hour == 21)
        #expect(chosenStartComponents.minute == 0)
        let afterChoice = try PlanningInteractionQA.inspect(
            scenario: scenario,
            seed: seed,
            targetID: target.workItemID,
            persistence: persistence
        )
        #expect(afterChoice.totalScheduledBlockCount == 0)
        #expect(afterChoice.targetEstimatedMinutes == nil)
        #expect(afterChoice.targetIntentCount == 0)
        #expect(afterChoice.seededIntentCount == 1)
        #expect(afterChoice.nonTargetEstimatedMinutes == 120)

        session.approve()
        await session.waitForCurrentOperation()
        #expect(session.phase == .applied)
        let applied = try PlanningInteractionQA.inspect(
            scenario: scenario,
            seed: seed,
            targetID: target.workItemID,
            persistence: persistence
        )
        #expect(applied.totalScheduledBlockCount == 1)
        #expect(applied.nonTargetScheduledBlockCount == 0)
        #expect(applied.targetEstimatedMinutes == nil)
        #expect(applied.targetIntentCount == 0)
        #expect(applied.seededIntentCount == 1)
        #expect(applied.nonTargetEstimatedMinutes == 120)
    }

    @Test("Physical QA D exposes and atomically applies the actual two-block split")
    func physicalQAScenarioDUsesActualSplitPipeline() async throws {
        let scenario = PlanningInteractionQAScenario.d
        let persistence = try PersistenceController.preview(
            currentTimeProvider: { scenario.referenceNow }
        )
        let seed = try await PlanningInteractionQA.prepare(
            scenario: scenario,
            persistence: persistence
        )
        let target = try await PlanningInteractionQA.createTargetForTesting(
            scenario: scenario,
            seed: seed,
            persistence: persistence
        )
        let session = PlanningInteractionSession(
            planningDataSource: PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: PlanningInteractionQA.calendar,
                currentTimeProvider: { scenario.referenceNow }
            ),
            calendar: PlanningInteractionQA.calendar,
            now: { scenario.referenceNow }
        )
        session.begin(target: target)
        session.setRequestedMinutes(120)
        session.setSelectedStartDate(scenario.referenceNow)
        session.setSelectedEndDate(scenario.referenceNow)

        session.requestProposal()
        await session.waitForCurrentOperation()
        #expect(session.phase == .shortage)

        session.requestSplitOptions()
        await session.waitForCurrentOperation()
        #expect(session.phase == .proposal)
        let generated = try #require(session.generated)
        let candidates = generated.requestScheduleCandidates
        #expect(candidates.count == 2)
        #expect(candidates.map(\.interval.durationMinutes) == [60, 60])
        #expect(candidates.reduce(0) { $0 + $1.interval.durationMinutes } == 120)
        #expect(!session.proposalChoices.isEmpty)

        session.approve()
        await session.waitForCurrentOperation()
        #expect(session.phase == .applied)

        let verification = ModelContext(persistence.container)
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        let targetBlocks = blocks.filter { $0.semanticWorkItemID == target.workItemID }
        #expect(targetBlocks.count == 2)
        #expect(targetBlocks.map {
            Int($0.plannedEnd.timeIntervalSince($0.plannedStart) / 60)
        }.sorted() == [60, 60])
        #expect(blocks.filter { $0.title == "QA 분할 경계 D" }.count == 1)
        let status = try PlanningInteractionQA.inspect(
            scenario: scenario,
            seed: seed,
            targetID: target.workItemID,
            persistence: persistence
        )
        #expect(status.targetSourceLinked == true)
        #expect(status.targetEstimatedMinutes == nil)
        #expect(status.targetIntentCount == 0)
    }

    @Test("Physical QA stale mutation invalidates the open proposal with zero writes")
    func physicalQAStaleWalkthroughUsesDomainMutationAndWritesNothing() async throws {
        let scenario = PlanningInteractionQAScenario.b
        let persistence = try PersistenceController.preview(
            currentTimeProvider: { scenario.referenceNow }
        )
        let seed = try await PlanningInteractionQA.prepare(
            scenario: scenario,
            persistence: persistence
        )
        let target = try await PlanningInteractionQA.createTargetForTesting(
            scenario: scenario,
            seed: seed,
            persistence: persistence
        )
        let session = PlanningInteractionSession(
            planningDataSource: PlanningCommandDataSource(
                store: persistence.planningOwner,
                calendar: PlanningInteractionQA.calendar,
                currentTimeProvider: { scenario.referenceNow }
            ),
            calendar: PlanningInteractionQA.calendar,
            now: { scenario.referenceNow }
        )
        session.begin(target: target)
        session.setRequestedMinutes(120)
        session.setSelectedStartDate(scenario.referenceNow)
        session.setSelectedEndDate(scenario.referenceNow)
        session.requestProposal()
        await session.waitForCurrentOperation()
        _ = try #require(session.generated)

        try await PlanningInteractionQA.mutateNonTargetReality(
            seed: seed,
            persistence: persistence
        )
        #expect(try PlanningInteractionQA.inspect(
            scenario: scenario,
            seed: seed,
            targetID: target.workItemID,
            persistence: persistence
        ).nonTargetEstimatedMinutes == 65)
        session.approve()
        await session.waitForCurrentOperation()

        #expect(session.phase == .failed(.stale))
        let status = try PlanningInteractionQA.inspect(
            scenario: scenario,
            seed: seed,
            targetID: target.workItemID,
            persistence: persistence
        )
        #expect(status.totalScheduledBlockCount == 0)
        #expect(status.nonTargetScheduledBlockCount == 0)
    }

    @Test("Physical QA D yields a real partial buffer and a normal zero when no window remains")
    func physicalQAScenarioDBufferPartialAndZero() async throws {
        let scenario = PlanningInteractionQAScenario.d
        let persistence = try PersistenceController.preview(
            currentTimeProvider: { scenario.referenceNow }
        )
        let seed = try await PlanningInteractionQA.prepare(
            scenario: scenario,
            persistence: persistence
        )
        let target = try await PlanningInteractionQA.createTargetForTesting(
            scenario: scenario,
            seed: seed,
            persistence: persistence
        )
        let dataSource = PlanningCommandDataSource(
            store: persistence.planningOwner,
            calendar: PlanningInteractionQA.calendar,
            currentTimeProvider: { scenario.referenceNow }
        )
        let session = PlanningInteractionSession(
            planningDataSource: dataSource,
            calendar: PlanningInteractionQA.calendar,
            now: { scenario.referenceNow }
        )
        session.begin(target: target)
        session.setMode(.buffer)
        session.setRequestedMinutes(180)
        session.setSelectedStartDate(scenario.referenceNow)
        session.setSelectedEndDate(scenario.referenceNow)
        session.requestProposal()
        await session.waitForCurrentOperation()

        #expect(session.phase == .proposal)
        let partial = try #require(session.generated)
        #expect(partial.request.mode == .buffer)
        #expect(partial.requestScheduleCandidates.count == 1)
        #expect(partial.requestScheduleCandidates.first?.interval.durationMinutes == 60)

        session.setMode(.completion)
        session.setRequestedMinutes(120)
        session.requestProposal()
        await session.waitForCurrentOperation()
        #expect(session.phase == .shortage)
        session.requestSplitOptions()
        await session.waitForCurrentOperation()
        #expect(session.phase == .proposal)
        session.approve()
        await session.waitForCurrentOperation()
        #expect(session.phase == .applied)

        let zeroReceipt = try await persistence.planningOwner.createWorkItem(
            values: WorkItemWriteValues(
                title: "QA 여유형 0",
                notes: PlanningInteractionQA.isolationMarker,
                status: .notStarted,
                estimatedMinutes: nil,
                isCritical: false,
                deadline: .none,
                placement: .standalone(lifeAreaID: seed.areaID)
            ),
            at: scenario.referenceNow
        )
        let zeroSession = PlanningInteractionSession(
            planningDataSource: dataSource,
            calendar: PlanningInteractionQA.calendar,
            now: { scenario.referenceNow }
        )
        zeroSession.begin(target: PlanningInteractionTarget(
            workItemID: zeroReceipt.id,
            projectID: nil,
            lifeAreaID: seed.areaID,
            title: "QA 여유형 0",
            areaName: seed.areaName
        ))
        zeroSession.setMode(.buffer)
        zeroSession.setRequestedMinutes(30)
        zeroSession.setSelectedStartDate(scenario.referenceNow)
        zeroSession.setSelectedEndDate(scenario.referenceNow)
        zeroSession.requestProposal()
        await zeroSession.waitForCurrentOperation()
        #expect(zeroSession.phase == .noAdditionalTime)
        #expect(try persistence.container.mainContext.fetchCount(
            FetchDescriptor<ScheduledBlock>()
        ) == 3)
    }

    @Test("Physical QA disk apply keeps source facts across relaunch and reset stays clean")
    func physicalQAStoreRelaunchAndResetIsolation() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(
            "PlanningInteractionPhysicalQA-\(UUID().uuidString)",
            isDirectory: true
        )
        defer { try? FileManager.default.removeItem(at: root) }
        let suiteName = "PlanningInteractionPhysicalQA.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let firstSession = Phase8CValidationEnvironment
            .activePlanningInteractionQASessionID(scenario: .b, defaults: defaults)
        let firstURL = try Phase8CValidationEnvironment.planningInteractionQAStoreURL(
            applicationSupportRoot: root,
            scenario: .b,
            sessionID: firstSession
        )
        let resetSession = Phase8CValidationEnvironment
            .rotatePlanningInteractionQASession(scenario: .b, defaults: defaults)
        let resetURL = try Phase8CValidationEnvironment.planningInteractionQAStoreURL(
            applicationSupportRoot: root,
            scenario: .b,
            sessionID: resetSession
        )
        #expect(firstURL != resetURL)
        var firstSeed: PlanningInteractionQASeed?
        var targetID: UUID?

        do {
            let persistence = try PersistenceController(
                store: .onDisk(firstURL),
                currentTimeProvider: { PlanningInteractionQAScenario.b.referenceNow }
            )
            firstSeed = try await PlanningInteractionQA.prepare(
                scenario: .b,
                persistence: persistence
            )
            let seed = try #require(firstSeed)
            let target = try await PlanningInteractionQA.createTargetForTesting(
                scenario: .b,
                seed: seed,
                persistence: persistence
            )
            targetID = target.workItemID
            let session = PlanningInteractionSession(
                planningDataSource: PlanningCommandDataSource(
                    store: persistence.planningOwner,
                    calendar: PlanningInteractionQA.calendar,
                    currentTimeProvider: { PlanningInteractionQAScenario.b.referenceNow }
                ),
                calendar: PlanningInteractionQA.calendar,
                now: { PlanningInteractionQAScenario.b.referenceNow }
            )
            session.begin(target: target)
            session.setRequestedMinutes(120)
            session.setSelectedStartDate(PlanningInteractionQAScenario.b.referenceNow)
            session.setSelectedEndDate(PlanningInteractionQAScenario.b.referenceNow)
            session.requestProposal()
            await session.waitForCurrentOperation()
            _ = try #require(session.generated?.proposal)
            session.approve()
            await session.waitForCurrentOperation()
            #expect(session.phase == .applied)
        }
        do {
            let persistence = try PersistenceController(
                store: .onDisk(firstURL),
                currentTimeProvider: { PlanningInteractionQAScenario.b.referenceNow }
            )
            let relaunched = try await PlanningInteractionQA.prepare(
                scenario: .b,
                persistence: persistence
            )
            #expect(relaunched == firstSeed)
            let status = try PlanningInteractionQA.inspect(
                scenario: .b,
                seed: relaunched,
                targetID: nil,
                persistence: persistence
            )
            #expect(status.seededPrerequisiteCount == 1)
            #expect(status.seededIntentCount == 1)
            #expect(status.totalScheduledBlockCount == 1)
            #expect(status.nonTargetScheduledBlockCount == 0)
            #expect(status.targetIdentityFound)
            #expect(status.targetSourceLinked == true)
            #expect(status.targetEstimatedMinutes == nil)
            #expect(status.targetIntentCount == 0)
            let block = try #require(
                try persistence.container.mainContext.fetch(FetchDescriptor<ScheduledBlock>()).first
            )
            #expect(block.semanticWorkItemID == targetID)
        }
        do {
            let persistence = try PersistenceController(
                store: .onDisk(resetURL),
                currentTimeProvider: { PlanningInteractionQAScenario.b.referenceNow }
            )
            #expect(try persistence.container.mainContext.fetchCount(
                FetchDescriptor<WorkItem>()
            ) == 0)
            #expect(try persistence.container.mainContext.fetchCount(
                FetchDescriptor<ScheduledBlock>()
            ) == 0)
        }
    }

    private var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }

    private func date(
        year: Int,
        month: Int,
        day: Int,
        hour: Int
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year,
            month: month,
            day: day,
            hour: hour
        ))!
    }
}
