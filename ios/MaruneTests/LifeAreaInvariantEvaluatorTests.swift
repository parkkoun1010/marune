import Foundation
import Testing
@testable import Marune

@Suite("LifeArea invariant evaluator")
struct LifeAreaInvariantEvaluatorTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_000_000)

    @Test("Active and archived nil ownership are separated and both block V6 readiness")
    func unresolvedOwnershipIncludesArchivedReality() {
        let activeProject = uuid(1)
        let archivedProject = uuid(2)
        let activeRoutine = uuid(3)
        let archivedRoutine = uuid(4)
        let snapshot = reality([
            .project: [
                project(activeProject, lifeAreaID: nil, archivedAt: nil),
                project(archivedProject, lifeAreaID: nil, archivedAt: now),
            ],
            .routine: [
                routine(activeRoutine, lifeAreaID: nil, archivedAt: nil),
                routine(archivedRoutine, lifeAreaID: nil, archivedAt: now),
            ],
        ])

        let status = LifeAreaInvariantEvaluator.evaluate(snapshot)

        #expect(status.activeUnresolvedProjectIDs == [activeProject])
        #expect(status.archivedUnresolvedProjectIDs == [archivedProject])
        #expect(status.activeUnresolvedRoutineIDs == [activeRoutine])
        #expect(status.archivedUnresolvedRoutineIDs == [archivedRoutine])
        #expect(status.brokenReferences.isEmpty)
        #expect(status.readiness.unresolvedProjectCount == 2)
        #expect(status.readiness.unresolvedRoutineCount == 2)
        #expect(status.readiness.brokenReferenceCount == 0)
        #expect(status.readiness.readyForUnifiedWorkItemV6 == false)
    }

    @Test("Valid explicit ownership is ready without persisting shadow state")
    func validOwnershipIsReady() {
        let area = uuid(10)
        let snapshot = reality([
            .lifeArea: [lifeArea(area)],
            .project: [project(uuid(11), lifeAreaID: area, archivedAt: nil)],
            .routine: [routine(uuid(12), lifeAreaID: area, archivedAt: now)],
        ])

        let status = LifeAreaInvariantEvaluator.evaluate(snapshot)

        #expect(status.unresolvedProjectIDs.isEmpty)
        #expect(status.unresolvedRoutineIDs.isEmpty)
        #expect(status.brokenReferences.isEmpty)
        #expect(status.readiness.readyForUnifiedWorkItemV6)
    }

    @Test("Non-null missing Area references are corruption, not unresolved nil ownership")
    func missingNonNullReferenceIsBroken() {
        let missingProjectArea = uuid(20)
        let missingRoutineArea = uuid(21)
        let projectID = uuid(22)
        let routineID = uuid(23)
        let snapshot = reality([
            .project: [project(projectID, lifeAreaID: missingProjectArea, archivedAt: nil)],
            .routine: [routine(routineID, lifeAreaID: missingRoutineArea, archivedAt: now)],
        ])

        let status = LifeAreaInvariantEvaluator.evaluate(snapshot)

        #expect(status.unresolvedProjectIDs.isEmpty)
        #expect(status.unresolvedRoutineIDs.isEmpty)
        #expect(status.brokenReferences == [
            LifeAreaInvariantBrokenReference(
                sourceKind: .project,
                sourceID: projectID,
                missingLifeAreaID: missingProjectArea
            ),
            LifeAreaInvariantBrokenReference(
                sourceKind: .routine,
                sourceID: routineID,
                missingLifeAreaID: missingRoutineArea
            ),
        ])
        #expect(status.readiness.brokenReferenceCount == 2)
        #expect(status.readiness.readyForUnifiedWorkItemV6 == false)
    }

    private func reality(
        _ values: [BackupModelKind: [OperationalBackupRecord]]
    ) -> OperationalRealitySnapshot {
        OperationalRealitySnapshot(capturedAt: now, recordsByModel: values)
    }

    private func lifeArea(_ id: UUID) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .lifeArea, id: id, payload: [
            "name": .string("Area"),
            "archivedAt": .null,
        ])
    }

    private func project(
        _ id: UUID,
        lifeAreaID: UUID?,
        archivedAt: Date?
    ) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .project, id: id, payload: [
            "title": .string("Project"),
            "lifeAreaID": .uuid(lifeAreaID),
            "archivedAt": .date(archivedAt),
        ])
    }

    private func routine(
        _ id: UUID,
        lifeAreaID: UUID?,
        archivedAt: Date?
    ) -> OperationalBackupRecord {
        OperationalBackupRecord(modelKind: .routine, id: id, payload: [
            "title": .string("Routine"),
            "lifeAreaID": .uuid(lifeAreaID),
            "archivedAt": .date(archivedAt),
        ])
    }

    private func uuid(_ suffix: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", suffix))!
    }
}
