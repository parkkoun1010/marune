import Testing
@testable import Marune

@MainActor
struct LifeStructureReorderCompletenessTests {
    @Test("LifeArea reorder rejects a partial active list without mutation")
    func lifeAreaPartialReorderIsRejected() throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let first = try service.createLifeArea(name: "첫째")
        let second = try service.createLifeArea(name: "둘째")
        let original = [first.sortOrder, second.sortOrder]

        expectDomainError(.lifeAreaReorderMustContainEntireActiveList) {
            try service.reorderLifeAreas([second])
        }

        #expect([first.sortOrder, second.sortOrder] == original)
    }

    @Test("LifeArea reorder rejects an extra external object without mutation")
    func lifeAreaExternalObjectIsRejected() throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let first = try service.createLifeArea(name: "첫째")
        let second = try service.createLifeArea(name: "둘째")
        let external = LifeArea(name: "외부", sortOrder: 2)
        let original = [first.sortOrder, second.sortOrder]

        expectDomainError(.lifeAreaReorderMustContainEntireActiveList) {
            try service.reorderLifeAreas([second, first, external])
        }

        #expect([first.sortOrder, second.sortOrder] == original)
        #expect(external.sortOrder == 2)
    }

    @Test("Category reorder rejects a partial active group without mutation")
    func categoryPartialGroupIsRejected() throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let area = try service.createLifeArea(name: "영역")
        let first = try service.createActivityCategory(name: "첫째", lifeArea: area)
        let second = try service.createActivityCategory(name: "둘째", lifeArea: area)
        let original = [first.sortOrder, second.sortOrder]

        expectDomainError(.activityCategoryReorderMustContainEntireActiveGroup) {
            try service.reorderActivityCategories([second], in: area)
        }

        #expect([first.sortOrder, second.sortOrder] == original)
    }

    @Test("Unassigned Category reorder also requires the complete active group")
    func unassignedCategoryCompletenessIsEnforced() throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let first = try service.createActivityCategory(name: "첫째")
        let second = try service.createActivityCategory(name: "둘째")
        let original = [first.sortOrder, second.sortOrder]

        expectDomainError(.activityCategoryReorderMustContainEntireActiveGroup) {
            try service.reorderActivityCategories([second], in: nil)
        }

        #expect([first.sortOrder, second.sortOrder] == original)
    }

    @Test("Complete LifeArea and Category reorder requests still succeed")
    func completeReordersSucceed() throws {
        let persistence = try PersistenceController.preview()
        let service = LifeStructureService(context: persistence.container.mainContext)
        let firstArea = try service.createLifeArea(name: "첫째")
        let secondArea = try service.createLifeArea(name: "둘째")
        let firstCategory = try service.createActivityCategory(name: "첫 분류", lifeArea: firstArea)
        let secondCategory = try service.createActivityCategory(name: "둘째 분류", lifeArea: firstArea)

        try service.reorderLifeAreas([secondArea, firstArea])
        try service.reorderActivityCategories([secondCategory, firstCategory], in: firstArea)

        #expect([secondArea.sortOrder, firstArea.sortOrder] == [0, 1])
        #expect([secondCategory.sortOrder, firstCategory.sortOrder] == [0, 1])
    }
}
