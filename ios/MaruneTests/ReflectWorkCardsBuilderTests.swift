import Foundation
import Testing
@testable import Marune

/// An array of numbers whose type is settled, so that comparing it with a literal is not ambiguous.
private func ints(_ values: Int...) -> [Int] { values }


/// The cards as the review builder makes them: which blocks reach them, whose they are, and how big
/// a done occurrence was. The week is 2026-08-10 to 08-16, read on Wednesday 08-19 at 15:00.
@Suite("Reflect work cards: the review builder")
struct ReflectWorkCardsBuilderTests {
    private let routineID = ReflectShareFixture.id(7_000)
    private let projectID = ReflectShareFixture.id(7_001)
    private let stepID = ReflectShareFixture.id(7_002)
    private let taskID = ReflectShareFixture.id(7_003)
    private let work = ReflectShareFixture.area(1, "일", order: 0)
    private let health = ReflectShareFixture.area(2, "건강", order: 1)

    /// A completed record the way Now writes it, with the size it was written with.
    private func completedRecord(
        _ ordinal: Int,
        block: PlanningSnapshotScheduledBlock,
        variant: RoutineDurationVariant?
    ) -> PlanningSnapshotExecution {
        PlanningSnapshotExecution(
            id: ReflectShareFixture.id(2_000 + ordinal), scheduledBlockID: block.id,
            state: .completed, source: .plannedPercentageEstimate,
            routineID: block.routineID, projectStepID: block.projectStepID,
            plannedStart: block.plannedStart, actualStart: nil, actualEnd: nil,
            actualDurationSeconds: Int(block.plannedEnd.timeIntervalSince(block.plannedStart)),
            isFinalized: true, hasActiveSession: false, durationVariant: variant
        )
    }

    private struct World {
        var reality: Phase7FReviewReality
        let routineBlocks: [PlanningSnapshotScheduledBlock]
        let projectBlocks: [PlanningSnapshotScheduledBlock]
        let taskBlock: PlanningSnapshotScheduledBlock

        func review() throws -> ReviewSnapshot {
            try ReviewSnapshotBuilder().build(
                reality: reality, selection: .lastCompletedWeek,
                period: ReflectRealityFixture.lastWeek, asOf: ReflectRealityFixture.asOf
            )
        }
    }

    /// Six routine occurrences, two project blocks of a step that has an intent, a block of a
    /// standalone task, and five blocks that no card counts.
    private func world(withVariants: Bool = true) throws -> World {
        func routineBlock(_ ordinal: Int, day: Int) -> PlanningSnapshotScheduledBlock {
            ReflectRealityFixture.block(
                ordinal, kind: .routineOccurrence, approval: .planningProposal, day: day, hour: 8,
                minutes: 30, routineID: routineID
            )
        }
        func projectBlock(_ ordinal: Int, day: Int) -> PlanningSnapshotScheduledBlock {
            ReflectRealityFixture.block(
                ordinal, kind: .projectStepWork, approval: .planningProposal, day: day, hour: 14,
                minutes: 60, projectID: projectID, stepID: stepID
            )
        }
        // 1: 최소 on the record, 평소 on the occurrence. 2: no size on the record, 줄임 on the
        // occurrence. 3: no size anywhere. 4: 평소 on the record, 줄임 on the occurrence.
        let routineBlocks = (1...6).map { routineBlock($0, day: 9 + $0) }
        let projectBlocks = [projectBlock(7, day: 10), projectBlock(8, day: 11)]
        let taskBlock = ReflectRealityFixture.block(
            9, kind: .projectStepWork, approval: .directUser, day: 12, hour: 16, minutes: 90,
            stepID: taskID
        )
        let superseded = ReflectRealityFixture.block(
            10, kind: .routineOccurrence, approval: .planningProposal, planState: .superseded,
            day: 13, hour: 9, minutes: 30, routineID: routineID
        )
        let cancelled = ReflectRealityFixture.block(
            11, kind: .projectStepWork, approval: .planningProposal, planState: .cancelled,
            day: 13, hour: 15, minutes: 60, projectID: projectID, stepID: stepID
        )
        let imported = ReflectRealityFixture.block(
            12, kind: .appleFixed, approval: .calendarImport, day: 14, minutes: 120
        )
        let sleep = ReflectRealityFixture.block(13, kind: .sleep, approval: .directUser, day: 14, minutes: 480)
        let noArea = ReflectRealityFixture.block(
            14, kind: .routineOccurrence, approval: .planningProposal, day: 15, hour: 21, minutes: 30,
            routineID: routineID
        )
        let executions = [
            completedRecord(1, block: routineBlocks[0], variant: .minimum),
            completedRecord(2, block: routineBlocks[1], variant: nil),
            completedRecord(3, block: routineBlocks[2], variant: nil),
            completedRecord(4, block: routineBlocks[3], variant: .normal),
            ReflectRealityFixture.enteredRecord(5, block: routineBlocks[4], state: .partial, minutes: 10),
            completedRecord(7, block: projectBlocks[0], variant: nil),
            ReflectRealityFixture.enteredRecord(8, block: projectBlocks[1], state: .partial, minutes: 45),
            completedRecord(9, block: taskBlock, variant: nil),
        ]
        // The blocks of an item that has an area. Only the planned ones of them are counted.
        let withArea = routineBlocks + projectBlocks + [taskBlock, superseded, cancelled]
        let areaIDs = Dictionary(uniqueKeysWithValues: withArea.map {
            ($0.id, ($0.kind == .routineOccurrence ? health : work).id)
        })
        var reality = ReflectRealityFixture.reality(
            period: ReflectRealityFixture.lastWeek,
            blocks: withArea + [imported, sleep, noArea],
            executions: executions,
            titles: Dictionary(uniqueKeysWithValues: (withArea + [imported, sleep, noArea]).map { ($0.id, "일정") }),
            areas: [work, health],
            areaIDs: areaIDs,
            sources: []
        )
        reality.workSources = ReviewWorkSources(
            routines: [ReviewWorkSources.RoutineSource(
                id: routineID, title: "운동", pace: .maintenance, isArchived: false,
                createdAt: ReflectRealityFixture.date(day: 1), sortOrder: 0
            )],
            projects: [ReviewWorkSources.ProjectSource(
                id: projectID, title: "취업 준비", pace: .frontline, status: .active, isArchived: false,
                createdAt: ReflectRealityFixture.date(day: 1), sortOrder: 0, deadline: nil,
                stepStatuses: [.completed, .notStarted]
            )]
        )
        if withVariants {
            reality.routineVariantsByBlockID = [
                routineBlocks[0].id: .normal, routineBlocks[1].id: .reduced,
                routineBlocks[3].id: .reduced,
            ]
        }
        // An intent for the step makes the facts of its blocks name the step and not the project.
        let intent = try ConfirmedCommitmentIntent(
            commitmentSource: .workItem(workItemID: stepID),
            policy: CommitmentPolicy(
                strength: .intended, role: .maintain, horizon: .weekly, allocationTarget: .none
            ),
            intentSource: .explicitPersistent, scope: .persistent
        )
        reality = Phase7FReviewReality(
            periodSnapshot: reality.periodSnapshot, calibrationSnapshot: reality.calibrationSnapshot,
            planningSnapshot: reality.planningSnapshot, planningRevisionScope: reality.planningRevisionScope,
            persistedIntents: [ReviewPersistedIntentSnapshot(
                id: ReflectShareFixture.id(7_100), intent: intent,
                confirmedAt: ReflectRealityFixture.date(day: 1),
                createdAt: ReflectRealityFixture.date(day: 1),
                updatedAt: ReflectRealityFixture.date(day: 1)
            )],
            sources: reality.sources, titlesByBlockID: reality.titlesByBlockID,
            lifeAreas: reality.lifeAreas, lifeAreaIDsByBlockID: reality.lifeAreaIDsByBlockID,
            workSources: reality.workSources, routineVariantsByBlockID: reality.routineVariantsByBlockID
        )
        return World(
            reality: reality, routineBlocks: routineBlocks, projectBlocks: projectBlocks, taskBlock: taskBlock
        )
    }

    @Test("a done occurrence's size is the record's, then the occurrence's, then 평소")
    func sizesComeFromTheRecordFirst() throws {
        let review = try world().review()
        let routine = try #require(review.workCards.routines.first)
        // Blocks 1 to 4 are done: 최소 from the record, 줄임 from the occurrence, 평소 by default,
        // and 평소 from a record that outranks a 줄임 occurrence. Block 5 is 일부 and 6 has no record.
        #expect(routine.planned == 6)
        #expect(routine.completed == 4)
        #expect(routine.partial == 1)
        #expect(ints(routine.normal, routine.reduced, routine.minimum) == [2, 1, 1])
    }

    @Test("without the size of the occurrences, the records still decide, and the rest are 평소")
    func sizesWithoutOccurrenceSizes() throws {
        let routine = try #require(try world(withVariants: false).review().workCards.routines.first)
        #expect(ints(routine.normal, routine.reduced, routine.minimum) == [3, 0, 1])
    }

    @Test("project time is by the block's own project, even when the fact names the step")
    func projectTimeFollowsTheBlocksProject() throws {
        let world = try world()
        let review = try world.review()
        // The intent made the facts of the project's blocks name the step, so the source of a
        // fact cannot say which project a block belongs to.
        let sources = Set(review.planExecutionFacts.filter {
            world.projectBlocks.map(\.id).contains($0.scheduledBlockID)
        }.map(\.source))
        #expect(sources == [.workItem(stepID)])
        let project = try #require(review.workCards.projects.first)
        #expect(project.id == projectID)
        // 완료 counts its 60 planned minutes and 일부 the 45 that were entered.
        #expect(project.doneMinutes == 105)
        #expect(project.hasBlocks)
    }

    @Test("blocks that no card counts are in no card, and the cards add up to the facts that are listed")
    func countedBlocksAddUp() throws {
        let world = try world()
        let review = try world.review()
        let cards = review.workCards
        // Superseded, cancelled, imported, sleep, and a block without an area are left out.
        #expect(review.areaTime.countedBlockIDs.count == 9)
        let routineBlocks = cards.routines.reduce(0) { $0 + $1.planned }
        let projectBlocks = world.projectBlocks.count
        let taskBlocks = 1
        #expect(routineBlocks + projectBlocks + taskBlocks == review.areaTime.countedBlockIDs.count)
        // The list of 일정별 기록 shows the same blocks.
        let presentation = ReviewPresentationMapper(calendar: ReflectRealityFixture.calendar).map(review)
        #expect(presentation.reflectFacts.count == review.areaTime.countedBlockIDs.count)
    }

    @Test("the cards do not enter the review revision")
    func cardsStayOutOfTheRevision() throws {
        let with = try world()
        var without = with
        without.reality.workSources = .empty
        without.reality.routineVariantsByBlockID = [:]
        #expect(try with.review().reviewRevision == without.review().reviewRevision)
        #expect(try without.review().workCards.routines.isEmpty)
        #expect(try without.review().workCards.projects.isEmpty)
    }

    @Test("a reality without sources has cards with no routine, no project, and no task")
    func noSourcesNoCards() throws {
        let review = try ReflectRealityFixture.mixedWeek().review()
        #expect(review.workCards == .empty)
    }
}
