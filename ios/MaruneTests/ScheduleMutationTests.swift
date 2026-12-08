import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ScheduleMutationTests {
    @Test("Internal update changes editable values but preserves kind")
    func internalUpdate() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "원래")
        )
        let updatedAt = ScheduleTestSupport.baseDate.addingTimeInterval(100)
        let updated = try await actor.updateInternalBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            draft: ScheduleTestSupport.blockDraft(
                title: " 수정된 작업 ",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(3_600),
                minutes: 45,
                notes: " 메모 ",
                location: " \n ",
                availability: .free,
                constraint: .protected,
                isUserLocked: true,
                blocksPlanningOverride: true,
                lifeAreaID: origin.lifeAreaID,
                activityCategoryID: origin.categoryID
            ),
            at: updatedAt
        )
        #expect(updated.kind == .flexibleWork)
        #expect(updated.title == "수정된 작업")
        #expect(updated.notes == "메모")
        #expect(updated.location == nil)
        #expect(updated.estimatedMinutes == 45)
        #expect(updated.constraint == .protected)
        #expect(updated.availability == .free)
        #expect(updated.blocksPlanning)
        #expect(updated.lifeAreaID == origin.lifeAreaID)
        #expect(updated.activityCategoryID == origin.categoryID)
        #expect(updated.updatedAt == updatedAt)
    }

    @Test("Derived origin cannot be edited through the general draft API")
    func derivedOriginIsImmutable() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let occurrence = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: origin.routineID)
        )
        await expectScheduleError(.unsupportedInternalBlockKind(.routineOccurrence)) {
            _ = try await actor.updateInternalBlock(
                id: occurrence.id,
                expectedUpdatedAt: occurrence.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "위조된 제목")
            )
        }
        let unchanged = try await actor.fetchBlock(id: occurrence.id)
        #expect(unchanged.title == "아침 루틴")
        #expect(unchanged.routineOccurrence == occurrence.routineOccurrence)
    }

    @Test("Derived edit changes time fields while preserving snapshots")
    func derivedTimeEdit() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let occurrence = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(
                routineID: origin.routineID,
                variant: .reduced,
                minutes: 20
            )
        )
        let newStart = ScheduleTestSupport.baseDate.addingTimeInterval(7_200)
        let edited = try await actor.updateDerivedBlock(
            id: occurrence.id,
            expectedUpdatedAt: occurrence.updatedAt,
            draft: DerivedScheduleBlockEditDraft(
                plannedStart: newStart,
                plannedEnd: newStart.addingTimeInterval(20 * 60),
                constraint: .hard,
                isUserLocked: true
            )
        )
        #expect(edited.plannedStart == newStart)
        #expect(edited.constraint == .hard)
        #expect(edited.title == occurrence.title)
        #expect(edited.routineOccurrence == occurrence.routineOccurrence)
        await expectScheduleError(.routineOccurrenceDurationMismatch(expectedMinutes: 20)) {
            _ = try await actor.updateDerivedBlock(
                id: edited.id,
                expectedUpdatedAt: edited.updatedAt,
                draft: DerivedScheduleBlockEditDraft(
                    plannedStart: newStart,
                    plannedEnd: newStart.addingTimeInterval(19 * 60),
                    constraint: .hard
                )
            )
        }
    }

    @Test("Stale updates fail before changing stored values")
    func staleUpdate() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(title: "원본")
        )
        let firstUpdate = try await actor.updateInternalBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            draft: ScheduleTestSupport.blockDraft(title: "첫 수정"),
            at: original.updatedAt.addingTimeInterval(10)
        )
        await expectScheduleError(.staleScheduleBlock(original.id)) {
            _ = try await actor.updateInternalBlock(
                id: original.id,
                expectedUpdatedAt: original.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "오래된 수정")
            )
        }
        let unchanged = try await actor.fetchBlock(id: original.id)
        #expect(unchanged.title == firstUpdate.title)
        #expect(unchanged.updatedAt == firstUpdate.updatedAt)
    }

    @Test("Cancelled and superseded blocks reject edits")
    func terminalStatesRejectEdits() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let cancelledSource = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(title: "취소")
        )
        let cancelled = try await actor.cancelBlock(
            id: cancelledSource.id,
            expectedUpdatedAt: cancelledSource.updatedAt
        )
        await expectScheduleError(.cancelledBlockCannotBeModified) {
            _ = try await actor.updateInternalBlock(
                id: cancelled.id,
                expectedUpdatedAt: cancelled.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "수정 불가")
            )
        }
        let supersededSource = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "대체")
        )
        let replacement = try await actor.supersedeInternalBlock(
            id: supersededSource.id,
            expectedUpdatedAt: supersededSource.updatedAt,
            replacement: ScheduleTestSupport.blockDraft(title: "새 일정")
        )
        let old = try await actor.fetchBlock(id: supersededSource.id)
        #expect(old.supersededByBlockID == replacement.id)
        await expectScheduleError(.supersededBlockCannotBeModified) {
            _ = try await actor.updateInternalBlock(
                id: old.id,
                expectedUpdatedAt: old.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "수정 불가")
            )
        }
    }

    @Test("External and calendar-import blocks reject edit and cancel")
    func externalOwnershipBoundary() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let externalID = try insertExternalBlock(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let external = try await actor.fetchBlock(id: externalID)
        await expectScheduleError(.externalBlockCannotBeEditedByScheduleService) {
            _ = try await actor.updateInternalBlock(
                id: external.id,
                expectedUpdatedAt: external.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "외부 수정")
            )
        }
        await expectScheduleError(.externalBlockCannotBeEditedByScheduleService) {
            _ = try await actor.cancelBlock(
                id: external.id,
                expectedUpdatedAt: external.updatedAt
            )
        }
    }

    @Test("Cancel preserves details and is idempotent without timestamp churn")
    func cancelAndIdempotency() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createRoutineOccurrenceBlock(
            ScheduleTestSupport.routineDraft(routineID: origin.routineID)
        )
        let cancelledAt = original.updatedAt.addingTimeInterval(100)
        let cancelled = try await actor.cancelBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            at: cancelledAt
        )
        let again = try await actor.cancelBlock(
            id: cancelled.id,
            expectedUpdatedAt: cancelled.updatedAt,
            at: cancelledAt.addingTimeInterval(100)
        )
        #expect(cancelled.planState == .cancelled)
        #expect(cancelled.cancelledAt == cancelledAt)
        #expect(cancelled.routineOccurrence == original.routineOccurrence)
        #expect(again.updatedAt == cancelled.updatedAt)
        #expect(again.cancelledAt == cancelled.cancelledAt)
    }

    @Test("Supersede atomically creates a same-kind replacement and preserves old execution")
    func supersedeAndExecutionPreservation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "기존 일정")
        )
        try insertExecutionRecord(for: original.id, in: persistence)
        let freshActor = ScheduleTestSupport.makeActor(persistence)
        let at = original.updatedAt.addingTimeInterval(200)
        let replacement = try await freshActor.supersedeInternalBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            replacement: ScheduleTestSupport.blockDraft(
                title: "대체 일정",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(3_600)
            ),
            at: at
        )
        let old = try await freshActor.fetchBlock(id: original.id)
        #expect(replacement.id != original.id)
        #expect(replacement.kind == original.kind)
        #expect(replacement.planState == .planned)
        #expect(replacement.approvedAt == at)
        #expect(old.planState == .superseded)
        #expect(old.supersededAt == at)
        #expect(old.supersededByBlockID == replacement.id)
        #expect(old.executionRecordCount == 1)
        #expect(replacement.executionRecordCount == 0)
        await expectScheduleError(.blockAlreadySuperseded) {
            _ = try await freshActor.cancelBlock(
                id: old.id,
                expectedUpdatedAt: old.updatedAt
            )
        }
    }

    @Test("Derived supersede copies immutable origin detail snapshots")
    func derivedSupersede() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(stepID: origin.projectStepID, minutes: 30)
        )
        let newStart = ScheduleTestSupport.baseDate.addingTimeInterval(8_000)
        let replacement = try await actor.supersedeDerivedBlock(
            id: original.id,
            expectedUpdatedAt: original.updatedAt,
            replacement: DerivedScheduleBlockEditDraft(
                plannedStart: newStart,
                plannedEnd: newStart.addingTimeInterval(30 * 60),
                constraint: .flexible
            )
        )
        #expect(replacement.kind == .projectStepWork)
        #expect(replacement.title == original.title)
        #expect(replacement.projectWorkBlock?.projectIDSnapshot == origin.projectID)
        #expect(replacement.projectWorkBlock?.projectStepIDSnapshot == origin.projectStepID)
        #expect(replacement.projectWorkBlock?.allocatedMinutesSnapshot == 30)
    }

    @Test("Derived update and supersede cannot bypass a live WorkItem deadline")
    func derivedMutationsEnforceWorkItemDeadline() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let origin = try await ScheduleTestSupport.seedOrigins(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createProjectWorkBlock(
            ScheduleTestSupport.projectDraft(stepID: origin.projectStepID, minutes: 30)
        )
        let context = persistence.container.mainContext
        let workItemID = origin.projectStepID
        var descriptor = FetchDescriptor<WorkItem>(
            predicate: #Predicate<WorkItem> { $0.id == workItemID }
        )
        descriptor.fetchLimit = 1
        let item = try #require(try context.fetch(descriptor).first)
        let boundary = ScheduleTestSupport.baseDate.addingTimeInterval(90 * 60)
        item.deadline = .exactDateTime(boundary)
        try context.save()

        let lateStart = boundary.addingTimeInterval(-10 * 60)
        let lateDraft = DerivedScheduleBlockEditDraft(
            plannedStart: lateStart,
            plannedEnd: lateStart.addingTimeInterval(30 * 60),
            constraint: .flexible,
            deadline: nil
        )
        await expectScheduleError(.projectWorkBlockExceedsDeadline(workItemID)) {
            _ = try await actor.updateDerivedBlock(
                id: original.id,
                expectedUpdatedAt: original.updatedAt,
                draft: lateDraft
            )
        }
        await expectScheduleError(.projectWorkBlockExceedsDeadline(workItemID)) {
            _ = try await actor.supersedeDerivedBlock(
                id: original.id,
                expectedUpdatedAt: original.updatedAt,
                replacement: lateDraft
            )
        }
    }

    @Test("Batch cancellation validates all versions before one mutation")
    func batchCancellationAndAtomicStaleFailure() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let first = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "첫째")
        )
        let second = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "둘째",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
            )
        )
        await expectScheduleError(.scheduleBatchContainsDuplicateID) {
            _ = try await actor.cancelBlocks(
                ids: [first.id, first.id],
                expectedVersions: [first.id: first.updatedAt]
            )
        }
        await expectScheduleError(.staleScheduleBlock(second.id)) {
            _ = try await actor.cancelBlocks(
                ids: [first.id, second.id],
                expectedVersions: [
                    first.id: first.updatedAt,
                    second.id: second.updatedAt.addingTimeInterval(-1),
                ]
            )
        }
        #expect(try await actor.fetchBlock(id: first.id).planState == .planned)
        #expect(try await actor.fetchBlock(id: second.id).planState == .planned)

        let cancelled = try await actor.cancelBlocks(
            ids: [first.id, second.id],
            expectedVersions: [
                first.id: first.updatedAt,
                second.id: second.updatedAt,
            ],
            at: ScheduleTestSupport.baseDate.addingTimeInterval(500)
        )
        #expect(cancelled.allSatisfy { $0.planState == .cancelled })
    }

    private func insertExternalBlock(in persistence: PersistenceController) throws -> UUID {
        let context = persistence.container.mainContext
        let start = ScheduleTestSupport.baseDate
        let block = ScheduledBlock(
            title: "Apple 일정",
            kind: .appleFixed,
            constraint: .hard,
            availability: .busy,
            approvalSource: .calendarImport,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(3_600),
            approvedAt: start,
            createdAt: start,
            updatedAt: start
        )
        let link = ExternalEventLink(
            externalIdentifier: "external-id",
            acceptedContentHash: "hash",
            scheduledBlock: block,
            createdAt: start,
            updatedAt: start
        )
        context.insert(block)
        context.insert(link)
        try context.save()
        return block.id
    }

    private func insertExecutionRecord(
        for blockID: UUID,
        in persistence: PersistenceController
    ) throws {
        let context = persistence.container.mainContext
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.id == blockID }
        )
        descriptor.fetchLimit = 1
        let block = try #require(try context.fetch(descriptor).first)
        let record = ExecutionRecord(
            executionState: .completed,
            source: .manualDuration,
            scheduledBlockIDSnapshot: block.id,
            actualDurationSeconds: 60,
            titleSnapshot: block.title,
            originKind: block.kind,
            plannedStartSnapshot: block.plannedStart,
            plannedEndSnapshot: block.plannedEnd,
            finalizedAt: block.createdAt,
            scheduledBlock: block,
            createdAt: block.createdAt
        )
        context.insert(record)
        try context.save()
    }
}
