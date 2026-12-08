import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Direct Add Routine authority")
@MainActor
struct DirectAddRoutineAuthorityTests {
    @Test("Desired frequency does not fabricate minimum or duration")
    func desiredOnly() async throws {
        let fixture = try Fixture()
        let area = try fixture.area("건강")

        let receipt = try await fixture.owner.createDirectRoutine(
            values: fixture.values(areaID: area.id, desired: 4, duration: nil),
            minimumOccurrencesPerWeek: nil,
            at: fixture.now
        )

        let verification = ModelContext(fixture.container)
        let routine = try #require(verification.fetch(FetchDescriptor<Routine>()).first)
        #expect(receipt.id == routine.id)
        #expect(routine.targetOccurrencesPerWeek == 4)
        #expect(routine.normalMinutes == nil)
        #expect(routine.minimumMinutes == nil)
        #expect(try verification.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("An explicit minimum is one quantity-only weekly band")
    func explicitMinimum() async throws {
        let fixture = try Fixture()
        let area = try fixture.area("건강")

        let receipt = try await fixture.owner.createDirectRoutine(
            values: fixture.values(areaID: area.id, desired: 4, duration: 45),
            minimumOccurrencesPerWeek: 3,
            at: fixture.now
        )

        let verification = ModelContext(fixture.container)
        let routine = try #require(verification.fetch(FetchDescriptor<Routine>()).first)
        let row = try #require(
            verification.fetch(FetchDescriptor<ConfirmedPlanningIntent>()).first
        )
        #expect(routine.normalMinutes == 45)
        #expect(routine.reducedMinutes == 45)
        #expect(routine.minimumMinutes == 45)
        #expect(row.sourceStableID == receipt.id)
        #expect(row.sourceKindRaw == ConfirmedPlanningIntentSourceKind.routine.rawValue)
        #expect(row.roleRaw == CommitmentRole.unspecified.rawValue)
        #expect(row.strengthRaw == CommitmentStrength.intended.rawValue)
        #expect(row.targetModeRaw == ConfirmedPlanningIntentTargetMode.band.rawValue)
        #expect(row.targetUnitRaw == ConfirmedPlanningIntentTargetUnit.occurrences.rawValue)
        #expect(row.minimumValue == 3)
        #expect(row.desiredValue == 4)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("Minimum cannot exceed desired")
    func invalidMinimum() async throws {
        let fixture = try Fixture()
        let area = try fixture.area("건강")

        await #expect(throws: TargetValidationError.desiredBelowMinimum) {
            _ = try await fixture.owner.createDirectRoutine(
                values: fixture.values(areaID: area.id, desired: 3, duration: nil),
                minimumOccurrencesPerWeek: 4,
                at: fixture.now
            )
        }
        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<Routine>()) == 0)
    }

    @Test("Direct Add requires a positive desired weekly frequency")
    func zeroDesiredFrequency() async throws {
        let fixture = try Fixture()
        let area = try fixture.area("건강")

        await #expect(throws: DomainValidationError.routineTargetOccurrencesOutOfRange(0)) {
            _ = try await fixture.owner.createDirectRoutine(
                values: fixture.values(areaID: area.id, desired: 0, duration: nil),
                minimumOccurrencesPerWeek: nil,
                at: fixture.now
            )
        }
        let verification = ModelContext(fixture.container)
        #expect(try verification.fetchCount(FetchDescriptor<Routine>()) == 0)
    }

    @Test("A routine of a project takes the project's 카테고리 and 세부 카테고리, and a 완료 project is refused")
    func projectLink() async throws {
        let fixture = try Fixture()
        let health = try fixture.area("건강")
        let study = try fixture.area("학업")
        let reading = ActivityCategory(name: "독서", lifeArea: study, createdAt: fixture.now)
        let capstone = Project(
            title: "인공지능종합설계", status: .active, paceState: .frontline, lifeArea: study,
            activityCategory: reading, createdAt: fixture.now
        )
        let done = Project(
            title: "학회 발표", status: .completed, paceState: .maintenance, lifeArea: study,
            createdAt: fixture.now
        )
        fixture.context.insert(reading)
        fixture.context.insert(capstone)
        fixture.context.insert(done)
        try fixture.context.save()
        let healthID = health.id
        let doneID = done.id

        // The form sends the 카테고리 it shows and no 세부 카테고리; the project's win in the store.
        let receipt = try await fixture.owner.createDirectRoutine(
            values: fixture.values(areaID: healthID, desired: 3, duration: nil, projectID: capstone.id),
            minimumOccurrencesPerWeek: nil,
            at: fixture.now
        )

        let routine = try #require(ModelContext(fixture.container).fetch(FetchDescriptor<Routine>()).first)
        #expect(routine.id == receipt.id)
        #expect(routine.projectID == capstone.id)
        #expect(routine.lifeArea?.id == study.id)
        #expect(routine.activityCategory?.id == reading.id)

        await #expect(throws: DomainValidationError.cannotLinkToUnavailableProject) {
            _ = try await fixture.owner.createDirectRoutine(
                values: fixture.values(areaID: healthID, desired: 3, duration: nil, projectID: doneID),
                minimumOccurrencesPerWeek: nil,
                at: fixture.now
            )
        }
        #expect(try ModelContext(fixture.container).fetchCount(FetchDescriptor<Routine>()) == 1)
    }
}

@MainActor
private final class Fixture {
    let container: ModelContainer
    let context: ModelContext
    let owner: ScheduleStoreActor
    let now = Date(timeIntervalSince1970: 1_788_600_000)

    init() throws {
        let configuration = ModelConfiguration(
            "DirectAddRoutineAuthority",
            schema: Schema(versionedSchema: MaruneSchemaV11.self),
            isStoredInMemoryOnly: true,
            cloudKitDatabase: .none
        )
        container = try ModelContainer(
            for: Schema(versionedSchema: MaruneSchemaV11.self),
            configurations: [configuration]
        )
        context = container.mainContext
        context.autosaveEnabled = false
        owner = ScheduleStoreActor(modelContainer: container)
    }

    func area(_ name: String) throws -> LifeArea {
        let area = LifeArea(name: name, createdAt: now)
        context.insert(area)
        try context.save()
        return area
    }

    func values(areaID: UUID, desired: Int, duration: Int?, projectID: UUID? = nil) -> RoutineWriteValues {
        RoutineWriteValues(
            title: "운동",
            notes: nil,
            paceState: .maintenance,
            normalMinutes: duration,
            reducedMinutes: duration,
            minimumMinutes: duration,
            targetOccurrencesPerWeek: desired,
            lifeAreaID: areaID,
            activityCategoryID: nil,
            projectID: projectID
        )
    }
}
