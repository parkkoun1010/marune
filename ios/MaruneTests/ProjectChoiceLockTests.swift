import Foundation
import SwiftData
import Testing
@testable import Marune

/// A form or editor that offers a 프로젝트 and a 카테고리 (2026-11-21): choosing a project gives the item
/// the project's 카테고리 and locks it, so the form shows that one and no other; 없음 brings the choices
/// back with that 카테고리 still selected; a project with no 카테고리 leaves the choices as they are.
/// The forms read the lock from `ProjectLinkEntry.lockedLifeAreaID`, and the drafts do the choosing.
@MainActor
@Suite("A project locks the 카테고리 of an item")
struct ProjectChoiceLockTests {
    private let study = UUID()
    private let health = UUID()
    private let reading = UUID()
    private let capstone: ProjectLinkEntry
    private let album: ProjectLinkEntry
    /// A project that no screen makes (a project needs a 카테고리), whose 카테고리 is gone.
    private let homeless: ProjectLinkEntry

    init() {
        let studyArea = LifeArea(id: study, name: "학업")
        let healthArea = LifeArea(id: health, name: "건강")
        func project(_ title: String, in area: LifeArea?) -> ProjectLinkEntry {
            ProjectLinkEntry(Project(
                title: title, status: .active, paceState: .frontline, lifeArea: area,
                createdAt: Date(timeIntervalSince1970: 0)
            ))
        }
        capstone = project("인공지능종합설계", in: studyArea)
        album = project("앨범 데모", in: healthArea)
        homeless = project("떠돌이", in: nil)
    }

    // MARK: The lock rule

    @Test("The lock is the 카테고리 of the project the item belongs to")
    func lockRule() {
        let list = [capstone, album, homeless]
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: capstone.id, in: list) == study)
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: album.id, in: list) == health)
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: nil, in: list) == nil, "No project, no lock")
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: UUID(), in: list) == nil, "A project that is gone locks nothing")
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: homeless.id, in: list) == nil, "A project with no 카테고리 leaves the choices")
    }

    // MARK: + › 루틴

    @Test("+ › 루틴: a project locks the 카테고리, 없음 unlocks it and keeps it, a project without one changes nothing")
    func plusRoutine() {
        var draft = DirectAddRoutineDraft()
        draft.lifeAreaID = health

        draft.selectProject(capstone)
        #expect(draft.projectID == capstone.id)
        #expect(draft.lifeAreaID == study, "The routine takes the project's 카테고리")
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [capstone]) == study)

        draft.selectProject(nil)
        #expect(draft.projectID == nil)
        #expect(draft.lifeAreaID == study, "없음 keeps the 카테고리 the project gave")
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [capstone]) == nil, "The choices are back")

        draft.selectProject(homeless)
        #expect(draft.projectID == homeless.id)
        #expect(draft.lifeAreaID == study, "A project with no 카테고리 leaves the 카테고리 as it is")
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [homeless]) == nil)

        // Another project moves the 카테고리 to its own.
        draft.selectProject(album)
        #expect(draft.lifeAreaID == health)
    }

    // MARK: + › 일정 and + › 할 일

    @Test("+ › 일정: a project locks the 카테고리, 없음 unlocks it and keeps it, a project without one changes nothing")
    func plusSchedule() {
        var draft = DirectAddScheduleDraft()
        draft.lifeAreaID = health

        draft.selectProject(capstone)
        #expect(draft.projectID == capstone.id)
        #expect(draft.lifeAreaID == study)

        draft.selectProject(nil)
        #expect(draft.projectID == nil)
        #expect(draft.lifeAreaID == study)

        draft.selectProject(homeless)
        #expect(draft.projectID == homeless.id)
        #expect(draft.lifeAreaID == study)
    }

    @Test("+ › 할 일: a project locks the 카테고리 and drops a 세부 카테고리 of another one, 없음 keeps the 카테고리")
    func plusTask() {
        var draft = DirectAddTaskDraft()
        draft.lifeAreaID = health
        draft.activityCategoryID = reading

        draft.selectProject(capstone)
        #expect(draft.projectID == capstone.id)
        #expect(draft.lifeAreaID == study)
        #expect(draft.activityCategoryID == nil, "The 세부 카테고리 belonged to 건강")

        draft.selectProject(nil)
        #expect(draft.projectID == nil)
        #expect(draft.lifeAreaID == study, "없음 keeps the 카테고리 the project gave")

        // A project of the same 카테고리 keeps the task's own 세부 카테고리.
        draft.activityCategoryID = reading
        draft.selectProject(capstone)
        #expect(draft.activityCategoryID == reading)

        // A project with no 카테고리 changes neither.
        draft.selectProject(homeless)
        #expect(draft.projectID == homeless.id)
        #expect(draft.lifeAreaID == study)
        #expect(draft.activityCategoryID == reading)
    }

    // MARK: 보호 일정

    private func lifeFrameValue() throws -> RecurringTimePatternValue {
        try RecurringTimePatternValue(
            label: "수업", kind: .fixedCommitment, weekdays: try RecurringWeekdaySet(bitmask: 0b0000100),
            timeShape: .fixed(startMinute: 600, durationMinutes: 90), treatment: .unavailable,
            activeStartDateKey: nil, activeEndDateKey: nil, travelBeforeMinutes: 0, travelAfterMinutes: 0,
            origin: .manual, provenance: nil, createdAt: Date(timeIntervalSince1970: 0)
        )
    }

    @Test("The 보호 일정 + form: a project locks the 카테고리, 없음 unlocks it and keeps it, a project without one changes nothing")
    func lifeFrameForm() {
        var draft = LifeFrameNewItemDraft()
        draft.lifeAreaID = health

        draft.selectProject(capstone)
        #expect(draft.projectID == capstone.id)
        #expect(draft.lifeAreaID == study)
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [capstone]) == study)

        draft.selectProject(nil)
        #expect(draft.projectID == nil)
        #expect(draft.lifeAreaID == study)
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [capstone]) == nil)

        draft.selectProject(homeless)
        #expect(draft.projectID == homeless.id)
        #expect(draft.lifeAreaID == study)
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [homeless]) == nil)

        // The rows it saves carry the project and the 카테고리 the form showed.
        draft.selectProject(capstone)
        draft.label = "세미나"
        let values = try? draft.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        #expect(values?.allSatisfy { $0.lifeAreaID == study && $0.projectID == capstone.id } == true)
    }

    @Test("The 보호 일정 editor: a project locks the 카테고리, 없음 unlocks it and keeps it, a project without one changes nothing")
    func lifeFrameEditor() throws {
        var draft = LifeFrameEditDraft(try lifeFrameValue())
        draft.lifeAreaID = health

        draft.selectProject(capstone)
        #expect(draft.projectID == capstone.id)
        #expect(draft.lifeAreaID == study)
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [capstone]) == study)

        draft.selectProject(nil)
        #expect(draft.projectID == nil)
        #expect(draft.lifeAreaID == study, "없음 keeps the 카테고리 the project gave")
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [capstone]) == nil)

        draft.selectProject(homeless)
        #expect(draft.projectID == homeless.id)
        #expect(draft.lifeAreaID == study)
        #expect(ProjectLinkEntry.lockedLifeAreaID(of: draft.projectID, in: [homeless]) == nil)

        draft.selectProject(album)
        let saved = try draft.writeValues()
        #expect(saved.lifeAreaID == health, "What is saved is the 카테고리 the editor showed")
        #expect(saved.projectID == album.id)
    }

    // MARK: The routine editor

    @Test("The routine editor: a project locks the 카테고리 and the 세부 카테고리, 없음 unlocks them and keeps them, a project without a 카테고리 changes nothing")
    func routineEditor() async throws {
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let studyArea = LifeArea(name: "학업", sortOrder: 0, createdAt: Date(timeIntervalSince1970: 0))
        let healthArea = LifeArea(name: "건강", sortOrder: 1, createdAt: Date(timeIntervalSince1970: 0))
        let readingCategory = ActivityCategory(name: "독서", sortOrder: 0, lifeArea: studyArea, createdAt: Date(timeIntervalSince1970: 0))
        let walking = ActivityCategory(name: "걷기", sortOrder: 0, lifeArea: healthArea, createdAt: Date(timeIntervalSince1970: 0))
        let capstone = Project(
            title: "인공지능종합설계", status: .active, paceState: .frontline, lifeArea: studyArea,
            activityCategory: readingCategory, createdAt: Date(timeIntervalSince1970: 0)
        )
        let homeless = Project(
            title: "떠돌이", status: .active, paceState: .frontline, sortOrder: 1,
            createdAt: Date(timeIntervalSince1970: 1)
        )
        [studyArea, healthArea].forEach(context.insert)
        [readingCategory, walking].forEach(context.insert)
        context.insert(capstone)
        context.insert(homeless)
        try context.save()
        let model = RoutineListViewModel(context: context, owner: persistence.planningOwner)

        var draft = RoutineEditorDraft(title: "읽기", lifeAreaID: healthArea.id, activityCategoryID: walking.id)
        #expect(model.lockedLifeAreaID(for: draft) == nil)

        model.updateProjectSelection(capstone.id, in: &draft)
        #expect(draft.projectID == capstone.id)
        #expect(draft.lifeAreaID == studyArea.id, "The routine takes the project's 카테고리")
        #expect(draft.activityCategoryID == readingCategory.id, "…and its 세부 카테고리")
        #expect(model.lockedLifeAreaID(for: draft) == studyArea.id)

        model.updateProjectSelection(nil, in: &draft)
        #expect(draft.projectID == nil)
        #expect(draft.lifeAreaID == studyArea.id, "없음 keeps the 카테고리")
        #expect(draft.activityCategoryID == readingCategory.id, "…and the 세부 카테고리")
        #expect(model.lockedLifeAreaID(for: draft) == nil, "The choices are back")

        // A project with no 카테고리 leaves the 카테고리 and the 세부 카테고리 as they are, unlocked.
        model.updateProjectSelection(homeless.id, in: &draft)
        #expect(draft.projectID == homeless.id)
        #expect(draft.lifeAreaID == studyArea.id)
        #expect(draft.activityCategoryID == readingCategory.id)
        #expect(model.lockedLifeAreaID(for: draft) == nil)
    }
}
