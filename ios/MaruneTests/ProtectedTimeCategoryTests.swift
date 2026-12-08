import Foundation
import SwiftData
import Testing
@testable import Marune

/// The optional 카테고리 of a 보호 일정 item (2026-11-20, schema V8): one value per item, only an
/// active 카테고리 on a write, a change of it alone leaving the item's version and the 변경 기록 as
/// they were, and the 카테고리's archive and delete moving or clearing it without being held back.
@MainActor
@Suite("보호 일정 카테고리")
struct ProtectedTimeCategoryTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    // MARK: one value per item

    @Test("Every row an item saves takes its one 카테고리: sleep's 평일 and 주말, and each group of days")
    func everyRowOfAnItemTakesItsCategory() throws {
        let category = UUID()
        var sleep = LifeFrameNewItemDraft()
        sleep.label = "수면"
        sleep.dayPattern = .sleepDefault()
        sleep.dayPattern.requiresCompleteWeek = false
        sleep.dayPattern.selectMode(.weekdayWeekend)
        sleep.lifeAreaID = category
        let nights = try sleep.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        #expect(nights.count == 2)
        #expect(nights.allSatisfy { $0.lifeAreaID == category })

        var classes = LifeFrameNewItemDraft()
        classes.label = "수업"
        classes.dayPattern = .custom(rows: [
            FirstRunClockRowDraft(id: "a", weekdays: [2, 4], startMinute: 9 * 60, endMinute: 11 * 60),
            FirstRunClockRowDraft(id: "b", weekdays: [3], startMinute: 13 * 60, endMinute: 15 * 60),
        ])
        classes.lifeAreaID = category
        let groups = try classes.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
        #expect(groups.count == 2)
        #expect(groups.allSatisfy { $0.lifeAreaID == category })

        classes.lifeAreaID = nil
        #expect(try classes.writeValues(activeStartDateKey: nil, activeEndDateKey: nil)
            .allSatisfy { $0.lifeAreaID == nil })
    }

    @Test("The editor starts from the stored 카테고리, saves the one picked, and a change of it alone can be saved")
    func editorCarriesTheCategory() throws {
        let category = UUID()
        let stored = try value(label: "수업", lifeAreaID: category)
        var draft = LifeFrameEditDraft(stored)
        #expect(draft.lifeAreaID == category)
        #expect(!draft.canSave)
        #expect(try draft.writeValues().lifeAreaID == category)
        draft.lifeAreaID = nil
        #expect(draft.canSave)
        #expect(try draft.savedValue().lifeAreaID == nil)
        // Only the 카테고리 changed: everything else is the stored item.
        #expect(try draft.savedValue().withLabels(lifeAreaID: category, projectID: nil) == stored)
    }

    @Test("The editor lists the active 카테고리 in list order, and an archived one only when the item has it")
    func editorListsActiveCategoriesAndTheItemsArchivedOne() async throws {
        let persistence = try PersistenceController.preview(currentTimeProvider: { [now] in now })
        let owner = persistence.planningOwner
        let service = LifeStructureService(
            context: persistence.container.mainContext,
            operationalGate: persistence.operationalGate
        )
        let study = try service.createLifeArea(name: "학업", at: now)
        let music = try service.createLifeArea(name: "음악", at: now)
        let exercise = try service.createLifeArea(name: "운동", at: now)
        let item = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: music.id), at: now)
        let plain = try await owner.createRecurringTimePattern(values: writeValues(label: "저녁", lifeAreaID: nil), at: now)
        try service.archiveLifeArea(music, at: now)
        let model = LifeFrameListModel(owner: owner, now: { [now] in now })
        await model.load()

        let withArchived = model.categoryOptions(for: LifeFrameEditDraft(try #require(model.pattern(id: item.id))))
        #expect(withArchived.map(\.id) == [study.id, exercise.id, music.id])
        #expect(withArchived.last?.isArchived == true)
        let without = model.categoryOptions(for: LifeFrameEditDraft(try #require(model.pattern(id: plain.id))))
        #expect(without.map(\.id) == [study.id, exercise.id])
    }

    // MARK: writes

    @Test("A write takes only an existing, active 카테고리; an item keeps one it already has")
    func writesTakeOnlyAnActiveCategory() async throws {
        let persistence = try PersistenceController.preview(currentTimeProvider: { [now] in now })
        let owner = persistence.planningOwner
        let service = LifeStructureService(
            context: persistence.container.mainContext,
            operationalGate: persistence.operationalGate
        )
        let study = try service.createLifeArea(name: "학업", at: now)
        let music = try service.createLifeArea(name: "음악", at: now)

        let created = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: study.id), at: now)
        #expect(try await stored(created.id, owner).lifeAreaID == study.id)
        await #expect(throws: DomainValidationError.cannotAssignRecurringTimePatternToUnavailableLifeArea) {
            _ = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: UUID()), at: now)
        }

        try service.archiveLifeArea(music, at: now)
        await #expect(throws: DomainValidationError.cannotAssignRecurringTimePatternToUnavailableLifeArea) {
            _ = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: music.id), at: now)
        }
        await #expect(throws: DomainValidationError.cannotAssignRecurringTimePatternToUnavailableLifeArea) {
            _ = try await owner.updateRecurringTimePattern(
                id: created.id, values: writeValues(lifeAreaID: music.id), at: now
            )
        }
        await #expect(throws: DomainValidationError.cannotAssignRecurringTimePatternToUnavailableLifeArea) {
            _ = try await owner.confirmFirstRunReality([writeValues(label: "합주", lifeAreaID: music.id)], at: now)
        }
        // The + form adds its items with an active 카테고리.
        _ = try await owner.confirmFirstRunReality([writeValues(label: "합주", lifeAreaID: study.id)], at: now)
        #expect(try await owner.fetchRecurringTimePatterns().first { $0.label == "합주" }?.lifeAreaID == study.id)

        // An item whose 카테고리 was archived since keeps it when another field changes.
        try service.archiveLifeArea(study, at: now)
        _ = try await owner.updateRecurringTimePattern(
            id: created.id, values: writeValues(label: "전공 수업", lifeAreaID: study.id), at: now
        )
        let renamed = try await stored(created.id, owner)
        #expect(renamed.label == "전공 수업")
        #expect(renamed.lifeAreaID == study.id)
    }

    @Test("A change of the 카테고리 alone keeps the item's version and records nothing; a rename does as before")
    func categoryOnlyChangeKeepsTheVersion() async throws {
        let persistence = try PersistenceController.preview(currentTimeProvider: { [now] in now })
        let owner = persistence.planningOwner
        let study = try LifeStructureService(
            context: persistence.container.mainContext,
            operationalGate: persistence.operationalGate
        ).createLifeArea(name: "학업", at: now)
        let created = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: nil), at: now)
        let events = try ModelContext(persistence.container).fetchCount(FetchDescriptor<PlanningTrustEvent>())

        let later = now.addingTimeInterval(3_600)
        let receipt = try await owner.updateRecurringTimePattern(
            id: created.id, values: writeValues(lifeAreaID: study.id), at: later
        )
        #expect(receipt.updatedAt == created.updatedAt)
        let colored = try await stored(created.id, owner)
        #expect(colored.lifeAreaID == study.id)
        #expect(colored.updatedAt == created.updatedAt)
        #expect(try ModelContext(persistence.container).fetchCount(FetchDescriptor<PlanningTrustEvent>()) == events)

        let renamed = try await owner.updateRecurringTimePattern(
            id: created.id, values: writeValues(label: "전공 수업", lifeAreaID: study.id), at: later
        )
        #expect(renamed.updatedAt == later)
        #expect(try await stored(created.id, owner).lifeAreaID == study.id)
    }

    // MARK: the 카테고리's lifecycle

    @Test("Archiving a 카테고리 is not held back by 보호 일정; their color goes and comes back with it")
    func archiveIsNotBlockedAndTheColorFollows() async throws {
        let persistence = try PersistenceController.preview(currentTimeProvider: { [now] in now })
        let owner = persistence.planningOwner
        let service = LifeStructureService(
            context: persistence.container.mainContext,
            operationalGate: persistence.operationalGate
        )
        let study = try service.createLifeArea(name: "학업", at: now)
        let music = try service.createLifeArea(name: "음악", at: now)
        let item = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: music.id), at: now)

        // The colors the timeline draws: an active 카테고리's stored color (2026-11-21).
        func colors() async throws -> [UUID: LifeAreaColor] {
            Dictionary(uniqueKeysWithValues: try await owner.fetchLifeAreaList().compactMap { entry in
                entry.isArchived ? nil : entry.color.map { (entry.id, $0) }
            })
        }
        #expect(try await colors() == [study.id: LifeAreaColor.presets[0], music.id: LifeAreaColor.presets[1]])

        try service.archiveLifeArea(music, at: now)
        #expect(try await colors()[music.id] == nil)
        #expect(try await stored(item.id, owner).lifeAreaID == music.id)

        try service.restoreLifeArea(music, at: now)
        #expect(try await colors()[music.id] == LifeAreaColor.presets[1])
        #expect(try await stored(item.id, owner).lifeAreaID == music.id)
    }

    @Test("Deleting a 카테고리 with no items clears its 보호 일정 in the same save, and they never hold it back")
    func deleteClearsTheCategory() async throws {
        let persistence = try PersistenceController.preview(currentTimeProvider: { [now] in now })
        let owner = persistence.planningOwner
        let service = LifeStructureService(
            context: persistence.container.mainContext,
            operationalGate: persistence.operationalGate
        )
        let music = try service.createLifeArea(name: "음악", at: now)
        let item = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: music.id), at: now)
        let version = try await stored(item.id, owner).updatedAt
        try service.archiveLifeArea(music, at: now)

        let impact = try await owner.lifeAreaDeletionImpact(lifeAreaID: music.id)
        #expect(!impact.hasMovableDependents)
        _ = try await owner.deleteLifeAreaIfUnreferenced(
            lifeAreaID: music.id, expectedImpactFingerprint: impact.fingerprint, at: now
        )
        let cleared = try await stored(item.id, owner)
        #expect(cleared.lifeAreaID == nil)
        #expect(cleared.updatedAt == version)

        // The 카테고리 screen's own delete path does the same.
        let study = try service.createLifeArea(name: "학업", at: now)
        let other = try await owner.createRecurringTimePattern(
            values: writeValues(label: "수업", lifeAreaID: study.id), at: now
        )
        try service.archiveLifeArea(study, at: now)
        try service.permanentlyDeleteLifeArea(study)
        #expect(try await stored(other.id, owner).lifeAreaID == nil)
    }

    @Test("Deleting a 카테고리 by moving its items moves its 보호 일정 to the same 카테고리")
    func deleteWithMoveMovesTheCategory() async throws {
        let persistence = try PersistenceController.preview(currentTimeProvider: { [now] in now })
        let owner = persistence.planningOwner
        let service = LifeStructureService(
            context: persistence.container.mainContext,
            operationalGate: persistence.operationalGate
        )
        let music = try service.createLifeArea(name: "음악", at: now)
        let study = try service.createLifeArea(name: "학업", at: now)
        let routine = try await owner.createRoutine(
            values: RoutineWriteValues(
                title: "연습", notes: nil, paceState: .maintenance, normalMinutes: 30, reducedMinutes: 20,
                minimumMinutes: 10, targetOccurrencesPerWeek: 2, lifeAreaID: music.id, activityCategoryID: nil
            ),
            at: now
        )
        _ = try await owner.archiveRoutine(id: routine.id, at: now)
        let item = try await owner.createRecurringTimePattern(values: writeValues(lifeAreaID: music.id), at: now)
        try service.archiveLifeArea(music, at: now)

        let impact = try await owner.lifeAreaDeletionImpact(lifeAreaID: music.id)
        #expect(impact.hasMovableDependents)
        _ = try await owner.reassignDependentsAndDeleteLifeArea(
            sourceLifeAreaID: music.id,
            targetLifeAreaID: study.id,
            expectedImpactFingerprint: impact.fingerprint,
            at: now
        )
        #expect(try await stored(item.id, owner).lifeAreaID == study.id)
    }

    // MARK: helpers

    private func stored(_ id: UUID, _ owner: PlanningPersistenceOwner) async throws -> RecurringTimePatternValue {
        try #require(try await owner.fetchRecurringTimePatterns().first { $0.id == id })
    }

    private func writeValues(label: String = "수업", lifeAreaID: UUID?) -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: label,
            kind: .fixedCommitment,
            weekdays: try! RecurringWeekdaySet(bitmask: 0b0001010),
            timeShape: .fixed(startMinute: 10 * 60, durationMinutes: 120),
            treatment: .unavailable,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 0,
            travelAfterMinutes: 0,
            origin: .manual,
            provenance: nil,
            lifeAreaID: lifeAreaID
        )
    }

    private func value(label: String, lifeAreaID: UUID?) throws -> RecurringTimePatternValue {
        try writeValues(label: label, lifeAreaID: lifeAreaID).value(id: UUID(), createdAt: now, updatedAt: now)
    }
}
