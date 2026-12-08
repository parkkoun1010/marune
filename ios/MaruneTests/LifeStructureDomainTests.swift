import Foundation
import Testing
@testable import Marune

@MainActor
struct LifeStructureDomainTests {
    @Test("LifeArea rejects an empty name")
    func lifeAreaRejectsEmptyName() async throws {
        let fixture = try makeFixture()
        let service = fixture.service

        expectDomainError(.lifeAreaNameMustNotBeEmpty) {
            _ = try service.createLifeArea(name: "")
        }

        #expect(try service.fetchLifeAreas(scope: .all).isEmpty)
    }

    @Test("LifeArea rejects a whitespace-only name")
    func lifeAreaRejectsWhitespaceName() async throws {
        let fixture = try makeFixture()
        let service = fixture.service

        expectDomainError(.lifeAreaNameMustNotBeEmpty) {
            _ = try service.createLifeArea(name: "  \n\t ")
        }
    }

    @Test("ActivityCategory rejects an empty name")
    func activityCategoryRejectsEmptyName() async throws {
        let fixture = try makeFixture()
        let service = fixture.service

        expectDomainError(.activityCategoryNameMustNotBeEmpty) {
            _ = try service.createActivityCategory(name: "\n ")
        }

        #expect(try service.fetchActivityCategories(scope: .all).isEmpty)
    }

    @Test("LifeArea and ActivityCategory store trimmed names")
    func namesAreTrimmedBeforeStorage() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let area = try service.createLifeArea(name: " \n 창작 \t")
        let category = try service.createActivityCategory(name: "  작곡\n", lifeArea: area)

        #expect(area.name == "창작")
        #expect(category.name == "작곡")
    }

    @Test("Failed name validation leaves existing models unchanged")
    func failedNameValidationIsAtomic() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let originalDate = Date(timeIntervalSince1970: 101)
        let area = try service.createLifeArea(name: "건강", at: originalDate)
        let category = try service.createActivityCategory(
            name: "운동",
            lifeArea: area,
            at: originalDate
        )

        expectDomainError(.lifeAreaNameMustNotBeEmpty) {
            try service.updateLifeArea(
                area,
                name: " \n ",
                symbolName: "star",
                at: Date(timeIntervalSince1970: 102)
            )
        }
        expectDomainError(.activityCategoryNameMustNotBeEmpty) {
            try service.updateActivityCategory(
                category,
                name: "\t",
                lifeArea: nil,
                at: Date(timeIntervalSince1970: 102)
            )
        }

        #expect(area.name == "건강")
        #expect(area.sortOrder == 0)
        #expect(area.symbolName == nil)
        #expect(area.updatedAt == originalDate)
        #expect(category.name == "운동")
        #expect(category.sortOrder == 0)
        #expect(category.lifeArea?.id == area.id)
        #expect(category.updatedAt == originalDate)
    }

    @Test("Category creation in an archived LifeArea is rejected")
    func categoryCreationInArchivedAreaIsRejected() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let area = try service.createLifeArea(name: "보관 영역")
        try service.archiveLifeArea(area)

        expectDomainError(.cannotAssignCategoryToArchivedLifeArea) {
            _ = try service.createActivityCategory(name: "분류", lifeArea: area)
        }

        #expect(try service.fetchActivityCategories(scope: .all).isEmpty)
    }

    @Test("Category move to an archived LifeArea is rejected without mutation")
    func categoryMoveToArchivedAreaIsRejectedAtomically() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let originalDate = Date(timeIntervalSince1970: 201)
        let source = try service.createLifeArea(name: "활성 영역")
        let archived = try service.createLifeArea(name: "보관 영역")
        try service.archiveLifeArea(archived)
        let category = try service.createActivityCategory(
            name: "원래 이름",
            lifeArea: source,
            at: originalDate
        )

        expectDomainError(.cannotAssignCategoryToArchivedLifeArea) {
            try service.updateActivityCategory(
                category,
                name: "바뀌면 안 됨",
                lifeArea: archived,
                at: Date(timeIntervalSince1970: 202)
            )
        }

        #expect(category.name == "원래 이름")
        #expect(category.sortOrder == 0)
        #expect(category.lifeArea?.id == source.id)
        #expect(category.updatedAt == originalDate)
    }

    @Test("Archived Category cannot restore while its LifeArea is archived")
    func categoryRestoreRequiresActiveLifeArea() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let area = try service.createLifeArea(name: "영역")
        let category = try service.createActivityCategory(name: "분류", lifeArea: area)
        let archivedAt = Date(timeIntervalSince1970: 301)
        try service.archiveActivityCategory(category, at: archivedAt)
        try service.archiveLifeArea(area, at: archivedAt)

        expectDomainError(.cannotRestoreCategoryWhileLifeAreaIsArchived) {
            try service.restoreActivityCategory(
                category,
                at: Date(timeIntervalSince1970: 302)
            )
        }

        #expect(category.archivedAt == archivedAt)
        #expect(category.updatedAt == archivedAt)

        try service.restoreLifeArea(area)
        try service.restoreActivityCategory(category)
        #expect(category.archivedAt == nil)
    }

    @Test("LifeArea archive reports exact active relationship counts")
    func lifeAreaArchiveReportsExactCountsAndIsAtomic() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let originalDate = Date(timeIntervalSince1970: 401)
        let area = try lifeService.createLifeArea(name: "영역", at: originalDate)
        let category = try lifeService.createActivityCategory(name: "분류", lifeArea: area)
        let firstProject = Project(
            title: "프로젝트 1", lifeArea: area, createdAt: originalDate
        )
        let secondProject = Project(
            title: "프로젝트 2", lifeArea: area, createdAt: originalDate
        )
        let routine = Routine(
            title: "루틴", normalMinutes: 30, reducedMinutes: 15,
            minimumMinutes: 5, targetOccurrencesPerWeek: 3,
            lifeArea: area, createdAt: originalDate
        )
        let standalone = WorkItem(
            title: "독립 작업",
            estimatedMinutes: 30,
            standaloneLifeArea: area,
            createdAt: originalDate
        )
        context.insert(firstProject)
        context.insert(secondProject)
        context.insert(routine)
        context.insert(standalone)
        try context.save()

        expectDomainError(
            .lifeAreaArchiveBlocked(
                activeCategories: 1,
                activeProjects: 2,
                activeRoutines: 1,
                activeStandaloneWorkItems: 1
            )
        ) {
            try lifeService.archiveLifeArea(area, at: Date(timeIntervalSince1970: 402))
        }

        #expect(area.archivedAt == nil)
        #expect(area.updatedAt == originalDate)
        #expect(category.archivedAt == nil)
        #expect(firstProject.archivedAt == nil)
        #expect(secondProject.archivedAt == nil)
        #expect(routine.archivedAt == nil)
        #expect(standalone.status == .notStarted)
    }

    @Test("LifeArea archive succeeds when all linked objects are archived")
    func lifeAreaArchiveAllowsArchivedRelationships() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let projectService = ProjectService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "영역")
        let category = try lifeService.createActivityCategory(name: "분류", lifeArea: area)
        let project = try await projectService.createProject(title: "프로젝트", lifeArea: area)
        let routine = try await routineService.createRoutine(
            title: "루틴",
            normalMinutes: 20,
            reducedMinutes: 10,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 2,
            lifeArea: area,
            activityCategory: category
        )

        try await routineService.archiveRoutine(routine)
        try lifeService.archiveActivityCategory(category)
        try await projectService.archiveProject(project)
        try lifeService.archiveLifeArea(area)

        #expect(area.archivedAt != nil)
    }

    @Test("Category archive is blocked by active routines and allows archived routines")
    func categoryArchiveProtectsActiveRoutines() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let lifeService = LifeStructureService(context: context)
        let routineService = RoutineService(context: context, owner: PlanningPersistenceOwner(modelContainer: context.container))
        let area = try lifeService.createLifeArea(name: "영역")
        let category = try lifeService.createActivityCategory(name: "분류", lifeArea: area)
        let activeRoutine = try await routineService.createRoutine(
            title: "활성 루틴",
            normalMinutes: 20,
            reducedMinutes: 10,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 2,
            lifeArea: area,
            activityCategory: category
        )
        let archivedRoutine = try await routineService.createRoutine(
            title: "보관 루틴",
            normalMinutes: 20,
            reducedMinutes: 10,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 2,
            lifeArea: area,
            activityCategory: category
        )
        try await routineService.archiveRoutine(archivedRoutine)

        expectDomainError(.activityCategoryArchiveBlocked(activeRoutines: 1)) {
            try lifeService.archiveActivityCategory(category)
        }
        #expect(category.archivedAt == nil)

        try await routineService.archiveRoutine(activeRoutine)
        try lifeService.archiveActivityCategory(category)
        #expect(category.archivedAt != nil)
    }

    @Test("LifeArea reorder assigns contiguous order and updates only changed models")
    func lifeAreaReorderUpdatesOnlyChangedModels() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let originalDate = Date(timeIntervalSince1970: 501)
        let reorderedAt = Date(timeIntervalSince1970: 502)
        let first = try service.createLifeArea(name: "첫째", at: originalDate)
        let second = try service.createLifeArea(name: "둘째", at: originalDate)
        let third = try service.createLifeArea(name: "셋째", at: originalDate)

        try service.reorderLifeAreas([third, second, first], at: reorderedAt)

        #expect(third.sortOrder == 0)
        #expect(second.sortOrder == 1)
        #expect(first.sortOrder == 2)
        #expect(third.updatedAt == reorderedAt)
        #expect(second.updatedAt == originalDate)
        #expect(first.updatedAt == reorderedAt)
    }

    @Test("LifeArea reorder rejects duplicates and mixed archive states atomically")
    func lifeAreaReorderValidationIsAtomic() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let first = try service.createLifeArea(name: "첫째")
        let archived = try service.createLifeArea(name: "보관")
        try service.archiveLifeArea(archived)

        expectDomainError(.lifeAreaReorderContainsDuplicateID) {
            try service.reorderLifeAreas([first, first])
        }
        expectDomainError(.lifeAreaReorderMixesArchiveStates) {
            try service.reorderLifeAreas([archived, first])
        }

        #expect(first.sortOrder == 0)
        #expect(archived.sortOrder == 1)
    }

    @Test("Category reorder supports LifeArea and unassigned groups")
    func categoryReorderSupportsAreaAndUnassignedGroups() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let area = try service.createLifeArea(name: "창작")
        let first = try service.createActivityCategory(name: "작곡", lifeArea: area)
        let second = try service.createActivityCategory(name: "그림", lifeArea: area)
        let unassignedFirst = try service.createActivityCategory(name: "정리")
        let unassignedSecond = try service.createActivityCategory(name: "메모")

        try service.reorderActivityCategories([second, first], in: area)
        try service.reorderActivityCategories([unassignedSecond, unassignedFirst], in: nil)

        #expect(second.sortOrder == 0)
        #expect(first.sortOrder == 1)
        #expect(unassignedSecond.sortOrder == 0)
        #expect(unassignedFirst.sortOrder == 1)
    }

    @Test("Category reorder rejects duplicates and mixed groups atomically")
    func categoryReorderValidationIsAtomic() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let firstArea = try service.createLifeArea(name: "첫 영역")
        let secondArea = try service.createLifeArea(name: "둘째 영역")
        let first = try service.createActivityCategory(
            name: "첫 분류",
            lifeArea: firstArea
        )
        let second = try service.createActivityCategory(
            name: "둘째 분류",
            lifeArea: secondArea
        )

        expectDomainError(.activityCategoryReorderContainsDuplicateID) {
            try service.reorderActivityCategories([first, first], in: firstArea)
        }
        expectDomainError(.activityCategoryReorderContainsDifferentLifeArea) {
            try service.reorderActivityCategories([first, second], in: firstArea)
        }

        #expect(first.sortOrder == 0)
        #expect(second.sortOrder == 0)
    }

    @Test("LifeArea order persists after reopening a disk store")
    func lifeAreaOrderPersistsAfterDiskReopen() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MaruneReorderTests-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        defer { try? FileManager.default.removeItem(at: directory) }

        let expectedIDs: [UUID] = try {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let service = LifeStructureService(context: persistence.container.mainContext)
            let first = try service.createLifeArea(name: "첫째")
            let second = try service.createLifeArea(name: "둘째")
            try service.reorderLifeAreas([second, first])
            return [second.id, first.id]
        }()

        let reopenedIDs: [UUID] = try {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let service = LifeStructureService(context: persistence.container.mainContext)
            return try service.fetchLifeAreas(scope: .activeOnly).map(\.id)
        }()

        #expect(reopenedIDs == expectedIDs)
    }

    @Test("Initial setup stores only selected customized drafts in approved order")
    func initialSetupStoresCustomizedSelection() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        var drafts = LifeAreaSetupDraft.defaults
        drafts[0].name = "  음악 창작  "
        drafts[0].symbolName = "music.note"
        drafts[0].sortOrder = 5
        drafts[1].isIncluded = false
        drafts[5].sortOrder = 0

        let created = try service.createInitialLifeAreas(from: drafts)

        #expect(created.count == 5)
        #expect(created.first?.id == drafts[5].id)
        #expect(created.last?.id == drafts[0].id)
        #expect(created.last?.name == "음악 창작")
        #expect(created.last?.symbolName == "music.note")
        #expect(created.map(\.sortOrder) == Array(0..<5))
        #expect(!created.map(\.id).contains(drafts[1].id))
    }

    @Test("Initial setup rejects an empty selection")
    func initialSetupRequiresSelection() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let drafts = LifeAreaSetupDraft.defaults.map {
            LifeAreaSetupDraft(
                id: $0.id,
                name: $0.name,
                symbolName: $0.symbolName,
                isIncluded: false,
                sortOrder: $0.sortOrder
            )
        }

        expectDomainError(.lifeAreaSetupRequiresAtLeastOneArea) {
            _ = try service.createInitialLifeAreas(from: drafts)
        }
        #expect(try service.fetchLifeAreas(scope: .all).isEmpty)
    }

    @Test("Initial setup rejects duplicate UUIDs without inserting anything")
    func initialSetupRejectsDuplicateIDs() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let first = LifeAreaSetupDraft.defaults[0]

        expectDomainError(.lifeAreaSetupContainsDuplicateID) {
            _ = try service.createInitialLifeAreas(from: [first, first])
        }
        #expect(try service.fetchLifeAreas(scope: .all).isEmpty)
    }

    @Test("Initial setup validates all selected names before insertion")
    func initialSetupValidationIsAtomic() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        var drafts = Array(LifeAreaSetupDraft.defaults.prefix(2))
        drafts[1].name = " \n "

        expectDomainError(.lifeAreaNameMustNotBeEmpty) {
            _ = try service.createInitialLifeAreas(from: drafts)
        }
        #expect(try service.fetchLifeAreas(scope: .all).isEmpty)
    }

    @Test("Initial setup never overwrites existing fixed UUIDs")
    func initialSetupDoesNotOverwriteExistingAreas() async throws {
        let fixture = try makeFixture()
        let service = fixture.service
        let first = LifeAreaSetupDraft.defaults[0]
        let original = try #require(try service.createInitialLifeAreas(from: [first]).first)
        var changed = first
        changed.name = "덮어쓴 이름"

        expectDomainError(.lifeAreaSetupContainsExistingID) {
            _ = try service.createInitialLifeAreas(from: [changed])
        }

        let stored = try #require(try service.fetchLifeAreas(scope: .all).first)
        #expect(stored.id == original.id)
        #expect(stored.name == first.name)
        #expect(try service.fetchLifeAreas(scope: .all).count == 1)
    }

    private struct Fixture {
        let persistence: PersistenceController
        let service: LifeStructureService
    }

    private func makeFixture() throws -> Fixture {
        let persistence = try PersistenceController.preview()
        return Fixture(
            persistence: persistence,
            service: LifeStructureService(context: persistence.container.mainContext)
        )
    }
}
