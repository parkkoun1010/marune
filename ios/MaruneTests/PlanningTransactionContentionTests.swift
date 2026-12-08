import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct PlanningTransactionContentionTests {
    private enum ProbeError: Error {
        case intentionalRollback
        case staleExpectedVersion
    }

    private enum CompetingSaveOutcome: Equatable {
        case coherentConflict
        case silentStaleCommit(finalUpdatedAt: Date)
    }

    @Test("A registered SwiftData model auto-merges B's committed source version")
    func cachedContextAfterCompetingSave() throws {
        let fixture = try Fixture()
        let contextA = fixture.context()
        let cached = try fixture.block(fixture.sourceID, in: contextA)
        #expect(cached.updatedAt == fixture.version1)

        let contextB = fixture.context()
        let competing = try fixture.block(fixture.sourceID, in: contextB)
        competing.updatedAt = fixture.version2
        competing.notes = "context-b"
        try contextB.save()

        let refetchedInA = try fixture.block(fixture.sourceID, in: contextA)
        #expect(refetchedInA === cached)
        #expect(refetchedInA.updatedAt == fixture.version2)
    }

    @Test("A fresh Context C sees B's latest committed source")
    func freshContextAfterCompetingSave() throws {
        let fixture = try Fixture()
        let contextB = fixture.context()
        let sourceB = try fixture.block(fixture.sourceID, in: contextB)
        sourceB.updatedAt = fixture.version2
        try contextB.save()

        let contextC = fixture.context()
        let sourceC = try fixture.block(fixture.sourceID, in: contextC)
        #expect(sourceC.updatedAt == fixture.version2)
    }

    @Test("An intentional transaction throw persists neither supersede nor successor")
    func transactionRollback() throws {
        let fixture = try Fixture()
        let context = fixture.context()
        do {
            try context.transaction {
                let source = try fixture.block(fixture.sourceID, in: context)
                source.planState = .superseded
                source.supersededAt = fixture.version2
                source.updatedAt = fixture.version2
                let successor = fixture.successor()
                context.insert(successor)
                context.insert(fixture.detail(for: successor))
                throw ProbeError.intentionalRollback
            }
            Issue.record("Expected rollback throw")
        } catch ProbeError.intentionalRollback {
            // Expected.
        }

        let fresh = fixture.context()
        let source = try fixture.block(fixture.sourceID, in: fresh)
        #expect(source.planState == .planned)
        #expect(source.supersededAt == nil)
        #expect(try fresh.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
        #expect(try fresh.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
    }

    @Test("ScheduledBlock and ProjectWorkBlock commit in one transaction")
    func multiModelTransactionCommit() throws {
        let fixture = try Fixture()
        let context = fixture.context()
        try context.transaction {
            let source = try fixture.block(fixture.sourceID, in: context)
            source.planState = .superseded
            source.supersededAt = fixture.version2
            source.updatedAt = fixture.version2
            let successor = fixture.successor()
            let detail = fixture.detail(for: successor)
            source.supersededByBlockID = successor.id
            context.insert(successor)
            context.insert(detail)
        }

        let fresh = fixture.context()
        let source = try fixture.block(fixture.sourceID, in: fresh)
        #expect(source.planState == .superseded)
        #expect(source.supersededByBlockID == fixture.successorID)
        #expect(try fresh.fetchCount(FetchDescriptor<ScheduledBlock>()) == 2)
        #expect(try fresh.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 1)
        let detail = try #require(try fresh.fetch(FetchDescriptor<ProjectWorkBlock>()).first)
        #expect(detail.scheduledBlock?.id == fixture.successorID)
    }

    @Test("Fresh apply-side validation rejects V1 after B commits V2")
    func staleBeforeTransactionValidation() throws {
        let fixture = try Fixture()
        let contextB = fixture.context()
        let sourceB = try fixture.block(fixture.sourceID, in: contextB)
        sourceB.updatedAt = fixture.version2
        try contextB.save()

        let applyContext = fixture.context()
        do {
            try applyContext.transaction {
                let live = try fixture.block(fixture.sourceID, in: applyContext)
                guard live.updatedAt == fixture.version1 else {
                    throw ProbeError.staleExpectedVersion
                }
                applyContext.insert(fixture.successor())
            }
            Issue.record("Expected stale guard rejection")
        } catch ProbeError.staleExpectedVersion {
            // Expected.
        }

        let fresh = fixture.context()
        #expect(try fixture.block(fixture.sourceID, in: fresh).updatedAt == fixture.version2)
        #expect(try fresh.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    @Test("A save between validation and commit is a silent stale commit today")
    func competingSaveDuringApply() throws {
        let first = try runCompetingSaveProbe()
        let second = try runCompetingSaveProbe()
        #expect(first == .silentStaleCommit(finalUpdatedAt: Fixture.version3))
        #expect(second == first)
    }

    @Test("A single persistence owner serializes the writer before stale validation")
    func serializedOwnerRejectsCompetingVersion() throws {
        let fixture = try Fixture()
        let owner = PlanningPersistenceTestOwner(container: fixture.container)
        try owner.updateSource(id: fixture.sourceID, to: fixture.version2)
        let result = try owner.applyIfCurrent(
            id: fixture.sourceID,
            expectedUpdatedAt: fixture.version1,
            successor: fixture.successor()
        )
        #expect(result == .stale)

        let fresh = fixture.context()
        #expect(try fixture.block(fixture.sourceID, in: fresh).updatedAt == fixture.version2)
        #expect(try fresh.fetchCount(FetchDescriptor<ScheduledBlock>()) == 1)
    }

    private func runCompetingSaveProbe() throws -> CompetingSaveOutcome {
        let fixture = try Fixture()
        let applyContext = fixture.context()
        do {
            try applyContext.transaction {
                let applySource = try fixture.block(fixture.sourceID, in: applyContext)
                guard applySource.updatedAt == fixture.version1 else {
                    throw ProbeError.staleExpectedVersion
                }

                let competingContext = fixture.context()
                let competingSource = try fixture.block(fixture.sourceID, in: competingContext)
                competingSource.notes = "competing-writer"
                competingSource.updatedAt = fixture.version2
                try competingContext.save()

                applySource.planState = .superseded
                applySource.supersededAt = fixture.version3
                applySource.updatedAt = fixture.version3
                let successor = fixture.successor()
                applySource.supersededByBlockID = successor.id
                applyContext.insert(successor)
            }
        } catch {
            return .coherentConflict
        }

        let fresh = fixture.context()
        let final = try fixture.block(fixture.sourceID, in: fresh)
        return .silentStaleCommit(finalUpdatedAt: final.updatedAt)
    }

    @MainActor
    private struct Fixture {
        static let version1 = Date(timeIntervalSince1970: 2_000_000_000)
        static let version2 = version1.addingTimeInterval(10)
        static let version3 = version1.addingTimeInterval(20)

        let container: ModelContainer
        let sourceID = UUID(uuidString: "f1000000-0000-0000-0000-000000000001")!
        let successorID = UUID(uuidString: "f1000000-0000-0000-0000-000000000002")!
        let detailID = UUID(uuidString: "f1000000-0000-0000-0000-000000000003")!
        let version1 = Self.version1
        let version2 = Self.version2
        let version3 = Self.version3

        init() throws {
            container = try PersistenceController.preview().container
            let seed = context()
            seed.insert(ScheduledBlock(
                id: sourceID,
                title: "isolated-source",
                kind: .flexibleWork,
                planState: .planned,
                constraint: .flexible,
                availability: .busy,
                approvalSource: .directUser,
                plannedStart: version1.addingTimeInterval(3_600),
                plannedEnd: version1.addingTimeInterval(7_200),
                blocksPlanning: true,
                approvedAt: version1,
                createdAt: version1,
                updatedAt: version1
            ))
            try seed.save()
        }

        func context() -> ModelContext {
            let value = ModelContext(container)
            value.autosaveEnabled = false
            return value
        }

        func block(_ id: UUID, in context: ModelContext) throws -> ScheduledBlock {
            let descriptor = FetchDescriptor<ScheduledBlock>(
                predicate: #Predicate { $0.id == id }
            )
            return try #require(try context.fetch(descriptor).first)
        }

        func successor() -> ScheduledBlock {
            ScheduledBlock(
                id: successorID,
                title: "isolated-successor",
                kind: .flexibleWork,
                planState: .planned,
                constraint: .flexible,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: version1.addingTimeInterval(10_800),
                plannedEnd: version1.addingTimeInterval(14_400),
                blocksPlanning: true,
                approvedAt: version3,
                createdAt: version3,
                updatedAt: version3
            )
        }

        func detail(for successor: ScheduledBlock) -> ProjectWorkBlock {
            ProjectWorkBlock(
                id: detailID,
                projectIDSnapshot: UUID(uuidString: "f2000000-0000-0000-0000-000000000001"),
                projectStepIDSnapshot: UUID(uuidString: "f3000000-0000-0000-0000-000000000001"),
                projectTitleSnapshot: "isolated-project",
                stepTitleSnapshot: "isolated-step",
                estimatedMinutesSnapshot: 60,
                scheduledBlock: successor,
                createdAt: version3
            )
        }
    }
}

@MainActor
private final class PlanningPersistenceTestOwner {
    enum ApplyResult: Equatable {
        case applied
        case stale
    }

    private let context: ModelContext

    init(container: ModelContainer) {
        context = ModelContext(container)
        context.autosaveEnabled = false
    }

    func updateSource(id: UUID, to updatedAt: Date) throws {
        let source = try block(id)
        source.updatedAt = updatedAt
        try context.save()
    }

    func applyIfCurrent(
        id: UUID,
        expectedUpdatedAt: Date,
        successor: ScheduledBlock
    ) throws -> ApplyResult {
        var result = ApplyResult.stale
        try context.transaction {
            let source = try block(id)
            guard source.updatedAt == expectedUpdatedAt else { return }
            source.planState = .superseded
            source.supersededByBlockID = successor.id
            context.insert(successor)
            result = .applied
        }
        return result
    }

    private func block(_ id: UUID) throws -> ScheduledBlock {
        let descriptor = FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.id == id }
        )
        return try #require(try context.fetch(descriptor).first)
    }
}
