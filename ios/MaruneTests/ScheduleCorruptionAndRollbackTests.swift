import Foundation
import SwiftData
import Testing
@testable import Marune

private struct InjectedScheduleSaveFailure: Error, Sendable {}

@MainActor
struct ScheduleCorruptionAndRollbackTests {
    @Test("Kind/detail mismatch is reported and never repaired")
    func kindDetailMismatchIsPreserved() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try insertKindMismatch(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.scheduleKindDetailMismatch(blockID)) {
            _ = try await actor.fetchBlock(id: blockID)
        }
        let context = persistence.container.mainContext
        let stored = try fetchBlock(blockID, in: context)
        #expect(stored.kind == .routineOccurrence)
        #expect(stored.routineOccurrence == nil)
    }

    @Test("Multiple details on one block are reported without auto repair")
    func multipleDetailsAreDetected() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let blockID = try insertMultipleDetails(in: persistence)
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.multipleScheduleDetailsAreNotAllowed(blockID)) {
            _ = try await actor.fetchBlock(id: blockID)
        }
        let context = persistence.container.mainContext
        let stored = try fetchBlock(blockID, in: context)
        #expect(stored.routineOccurrence != nil)
        #expect(stored.projectWorkBlock != nil)
    }

    @Test("Pure detail validation identifies broken inverse ownership")
    func inverseCorruptionValidation() {
        let blockID = UUID()
        #expect(throws: ScheduleServiceError.scheduleDetailInverseIsCorrupted(blockID)) {
            try ScheduleDetailValidator.validate(
                kind: .routineOccurrence,
                blockID: blockID,
                hasExternalDetail: false,
                externalOwnerID: nil,
                hasRoutineDetail: true,
                routineOwnerID: UUID(),
                hasProjectDetail: false,
                projectOwnerID: nil
            )
        }
    }

    @Test("Classification corruption is surfaced as a typed error")
    func classificationCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let first = try service.createLifeArea(name: "첫 영역")
        let second = try service.createLifeArea(name: "둘째 영역")
        let category = try service.createActivityCategory(name: "분류", lifeArea: first)
        let start = ScheduleTestSupport.baseDate
        let block = ScheduledBlock(
            title: "손상 분류",
            kind: .maruneFixed,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(3_600),
            lifeArea: second,
            activityCategory: category
        )
        context.insert(block)
        try context.save()
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.scheduleClassificationIsCorrupted(block.id)) {
            _ = try await actor.fetchBlock(id: block.id)
        }
    }

    @Test("Stored title and timing violations surface as value corruption")
    func storedValueCorruption() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let start = ScheduleTestSupport.baseDate
        let block = ScheduledBlock(
            title: " \n ",
            kind: .maruneFixed,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(3_600)
        )
        context.insert(block)
        try context.save()

        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.scheduleValueIsCorrupted(block.id)) {
            _ = try await actor.fetchBlock(id: block.id)
        }

        let stored = try fetchBlock(block.id, in: context)
        #expect(stored.title == " \n ")
    }

    @Test("Injected create-save failure rolls back the new block")
    func createRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let failing = ScheduleTestSupport.makeActor(
            persistence,
            beforeSave: { throw InjectedScheduleSaveFailure() }
        )
        await expectScheduleError(.persistenceFailure) {
            _ = try await failing.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(title: "저장 실패")
            )
        }
        let verifier = ScheduleTestSupport.makeActor(persistence)
        let results = try await verifier.fetchBlocks(
            query: ScheduleQuery(
                start: ScheduleTestSupport.baseDate.addingTimeInterval(-1),
                end: ScheduleTestSupport.baseDate.addingTimeInterval(7_200)
            )
        )
        #expect(results.isEmpty)
    }

    @Test("Injected update-save failure restores the persisted value")
    func updateRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(title: "원본")
        )
        let failing = ScheduleTestSupport.makeActor(
            persistence,
            beforeSave: { throw InjectedScheduleSaveFailure() }
        )
        await expectScheduleError(.persistenceFailure) {
            _ = try await failing.updateInternalBlock(
                id: original.id,
                expectedUpdatedAt: original.updatedAt,
                draft: ScheduleTestSupport.blockDraft(title: "부분 수정")
            )
        }
        let verifier = ScheduleTestSupport.makeActor(persistence)
        let stored = try await verifier.fetchBlock(id: original.id)
        #expect(stored.title == "원본")
        #expect(stored.updatedAt == original.updatedAt)
    }

    @Test("Injected supersede-save failure leaves no replacement or old-state change")
    func supersedeRollback() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let original = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(title: "원본")
        )
        let failing = ScheduleTestSupport.makeActor(
            persistence,
            beforeSave: { throw InjectedScheduleSaveFailure() }
        )
        await expectScheduleError(.persistenceFailure) {
            _ = try await failing.supersedeInternalBlock(
                id: original.id,
                expectedUpdatedAt: original.updatedAt,
                replacement: ScheduleTestSupport.blockDraft(title: "대체 실패")
            )
        }
        let verifier = ScheduleTestSupport.makeActor(persistence)
        let stored = try await verifier.fetchBlock(id: original.id)
        let all = try await verifier.fetchBlocks(
            query: ScheduleQuery(
                start: ScheduleTestSupport.baseDate.addingTimeInterval(-1),
                end: ScheduleTestSupport.baseDate.addingTimeInterval(7_200)
            )
        )
        #expect(stored.planState == .planned)
        #expect(stored.supersededByBlockID == nil)
        #expect(all.map(\.id) == [original.id])
    }

    @Test("Cancelled and superseded state survives disk reopen")
    func terminalStatePersistence() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneScheduleTerminal-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }
        let ids = try await writeTerminalStates(to: storeURL)
        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let actor = ScheduleStoreActor(modelContainer: reopened.container)
        let cancelled = try await actor.fetchBlock(id: ids.cancelled)
        let superseded = try await actor.fetchBlock(id: ids.superseded)
        let replacement = try await actor.fetchBlock(id: ids.replacement)
        #expect(cancelled.planState == .cancelled)
        #expect(cancelled.cancelledAt != nil)
        #expect(superseded.planState == .superseded)
        #expect(superseded.supersededByBlockID == replacement.id)
        #expect(replacement.planState == .planned)
    }

    private func insertKindMismatch(in persistence: PersistenceController) throws -> UUID {
        let context = persistence.container.mainContext
        let start = ScheduleTestSupport.baseDate
        let block = ScheduledBlock(
            title: "상세 누락",
            kind: .routineOccurrence,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(1_800)
        )
        context.insert(block)
        try context.save()
        return block.id
    }

    private func insertMultipleDetails(in persistence: PersistenceController) throws -> UUID {
        let context = persistence.container.mainContext
        let start = ScheduleTestSupport.baseDate
        let block = ScheduledBlock(
            title: "상세 중복",
            kind: .routineOccurrence,
            plannedStart: start,
            plannedEnd: start.addingTimeInterval(1_800)
        )
        let occurrence = RoutineOccurrence(
            titleSnapshot: "루틴",
            plannedMinutesSnapshot: 30,
            scheduledBlock: block
        )
        let work = ProjectWorkBlock(
            stepTitleSnapshot: "단계",
            estimatedMinutesSnapshot: 30,
            scheduledBlock: block
        )
        context.insert(block)
        context.insert(occurrence)
        context.insert(work)
        try context.save()
        return block.id
    }

    private func fetchBlock(_ id: UUID, in context: ModelContext) throws -> ScheduledBlock {
        var descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate<ScheduledBlock> { $0.id == id }
        )
        descriptor.fetchLimit = 1
        return try #require(try context.fetch(descriptor).first)
    }

    private func writeTerminalStates(to storeURL: URL) async throws -> (
        cancelled: UUID,
        superseded: UUID,
        replacement: UUID
    ) {
        let persistence = try PersistenceController.temporaryDisk(at: storeURL)
        let actor = ScheduleStoreActor(modelContainer: persistence.container)
        let cancelSource = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(title: "취소 저장")
        )
        let cancelled = try await actor.cancelBlock(
            id: cancelSource.id,
            expectedUpdatedAt: cancelSource.updatedAt,
            at: cancelSource.updatedAt.addingTimeInterval(10)
        )
        let supersedeSource = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "대체 저장",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(4_000)
            )
        )
        let replacement = try await actor.supersedeInternalBlock(
            id: supersedeSource.id,
            expectedUpdatedAt: supersedeSource.updatedAt,
            replacement: ScheduleTestSupport.blockDraft(
                title: "대체 결과",
                start: ScheduleTestSupport.baseDate.addingTimeInterval(8_000)
            ),
            at: supersedeSource.updatedAt.addingTimeInterval(10)
        )
        return (cancelled.id, supersedeSource.id, replacement.id)
    }
}
