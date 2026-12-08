import Foundation
import SwiftData
import Testing
@testable import Marune

@MainActor
struct ScheduleValueValidationTests {
    @Test("Schedule DTOs are Sendable immutable values")
    func dtoTypesAreSendable() {
        requireSendable(ScheduleBlockSnapshot.self)
        requireSendable(ScheduleBlockDraft.self)
        requireSendable(ScheduleQuery.self)
        requireSendable(RoutineOccurrenceBlockDraft.self)
        requireSendable(ProjectWorkBlockDraft.self)
        requireSendable(FutureBlockImpactSnapshot.self)
    }

    @Test("Empty titles and invalid base ranges are rejected without insertion")
    func titleAndRangeValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.scheduleTitleMustNotBeEmpty) {
            _ = try await actor.createMaruneFixedBlock(
                ScheduleTestSupport.blockDraft(title: " \n ")
            )
        }
        let start = ScheduleTestSupport.baseDate
        await expectScheduleError(.invalidPlannedRange) {
            _ = try await actor.createMaruneFixedBlock(
                ScheduleBlockDraft(
                    title: "잘못된 시간",
                    plannedStart: start,
                    plannedEnd: start
                )
            )
        }
        let context = persistence.container.mainContext
        #expect(try context.fetch(FetchDescriptor<ScheduledBlock>()).isEmpty)
    }

    @Test("Optional strings trim to values or nil")
    func optionalStringNormalization() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let snapshot = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(
                title: "  고정 일정 \n",
                notes: " \n ",
                location: "  연습실  "
            )
        )
        #expect(snapshot.title == "고정 일정")
        #expect(snapshot.notes == nil)
        #expect(snapshot.location == "연습실")
    }

    @Test("Negative estimates and invalid availability windows are rejected")
    func estimateAndWindowValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let start = ScheduleTestSupport.baseDate
        await expectScheduleError(.estimatedMinutesMustNotBeNegative) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleBlockDraft(
                    title: "음수",
                    plannedStart: start,
                    plannedEnd: start.addingTimeInterval(3_600),
                    estimatedMinutes: -1
                )
            )
        }
        await expectScheduleError(.invalidAvailabilityWindow) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    earliestStart: start.addingTimeInterval(1),
                    latestEnd: start.addingTimeInterval(3_600)
                )
            )
        }
        await expectScheduleError(.invalidAvailabilityWindow) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    earliestStart: start,
                    latestEnd: start
                )
            )
        }
    }

    @Test("Zoned schedules require a valid IANA identifier")
    func zonedTimeZoneValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.invalidZonedTimeZone) {
            _ = try await actor.createMaruneFixedBlock(
                ScheduleTestSupport.blockDraft(
                    timeSemantics: .zoned,
                    timeZoneIdentifier: "Not/AZone"
                )
            )
        }
        let valid = try await actor.createMaruneFixedBlock(
            ScheduleTestSupport.blockDraft(
                timeSemantics: .zoned,
                timeZoneIdentifier: "  Asia/Seoul "
            )
        )
        #expect(valid.timeZoneIdentifier == "Asia/Seoul")
    }

    @Test("All-day keys are required, Gregorian-valid, ordered, and exclusive")
    func allDayValidation() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.invalidAllDayConfiguration) {
            _ = try await actor.createLifeBlock(
                kind: .recovery,
                draft: ScheduleTestSupport.blockDraft(timeSemantics: .allDay)
            )
        }
        await expectScheduleError(.invalidAllDayDateKey("2026-02-29")) {
            _ = try await actor.createLifeBlock(
                kind: .recovery,
                draft: ScheduleTestSupport.blockDraft(
                    timeSemantics: .allDay,
                    allDayStartDateKey: "2026-02-29",
                    allDayEndDateKey: "2026-03-01"
                )
            )
        }
        await expectScheduleError(.invalidAllDayConfiguration) {
            _ = try await actor.createLifeBlock(
                kind: .recovery,
                draft: ScheduleTestSupport.blockDraft(
                    timeSemantics: .allDay,
                    allDayStartDateKey: "2028-02-29",
                    allDayEndDateKey: "2028-02-29"
                )
            )
        }
        let leapDay = try await actor.createLifeBlock(
            kind: .recovery,
            draft: ScheduleTestSupport.blockDraft(
                timeSemantics: .allDay,
                allDayStartDateKey: " 2028-02-29 ",
                allDayEndDateKey: "2028-03-01"
            )
        )
        #expect(leapDay.isAllDay)
        #expect(leapDay.allDayStartDateKey == "2028-02-29")
        #expect(!leapDay.blocksPlanning)
    }

    @Test("Non-all-day schedules reject local date keys")
    func nonAllDayRejectsKeys() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        await expectScheduleError(.invalidAllDayConfiguration) {
            _ = try await actor.createMaruneFixedBlock(
                ScheduleTestSupport.blockDraft(
                    allDayStartDateKey: "2028-02-29",
                    allDayEndDateKey: "2028-03-01"
                )
            )
        }
    }

    @Test("Free and all-day defaults do not block planning, while overrides win")
    func blocksPlanningPolicy() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let actor = ScheduleTestSupport.makeActor(persistence)
        let free = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "비어 있음",
                availability: .free
            )
        )
        let allDay = try await actor.createLifeBlock(
            kind: .intentionalBuffer,
            draft: ScheduleTestSupport.blockDraft(
                title: "종일",
                timeSemantics: .allDay,
                allDayStartDateKey: "2028-02-29",
                allDayEndDateKey: "2028-03-01"
            )
        )
        let overridden = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                title: "명시적 차단",
                availability: .free,
                blocksPlanningOverride: true
            )
        )
        #expect(!free.blocksPlanning)
        #expect(!allDay.blocksPlanning)
        #expect(overridden.blocksPlanning)
    }

    @Test("Archived and missing classification selections are explicit errors")
    func archivedAndMissingSelections() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let archivedArea = try service.createLifeArea(name: "보관 영역")
        try service.archiveLifeArea(archivedArea)
        let archivedCategory = try service.createActivityCategory(name: "보관 분류")
        try service.archiveActivityCategory(archivedCategory)
        let actor = ScheduleTestSupport.makeActor(persistence)

        await expectScheduleError(.cannotAssignScheduleToArchivedLifeArea) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(lifeAreaID: archivedArea.id)
            )
        }
        await expectScheduleError(.cannotAssignScheduleToArchivedCategory) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(activityCategoryID: archivedCategory.id)
            )
        }
        let missingArea = UUID()
        await expectScheduleError(.lifeAreaSelectionNotFound(missingArea)) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(lifeAreaID: missingArea)
            )
        }
        let missingCategory = UUID()
        await expectScheduleError(.activityCategorySelectionNotFound(missingCategory)) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(activityCategoryID: missingCategory)
            )
        }
    }

    @Test("Classification requires exact optional LifeArea equality")
    func exactClassificationRule() async throws {
        let persistence = try ScheduleTestSupport.makePersistence()
        let context = persistence.container.mainContext
        let service = LifeStructureService(context: context)
        let first = try service.createLifeArea(name: "첫 영역")
        let second = try service.createLifeArea(name: "둘째 영역")
        let classified = try service.createActivityCategory(name: "분류", lifeArea: first)
        let unassigned = try service.createActivityCategory(name: "미분류")
        let actor = ScheduleTestSupport.makeActor(persistence)

        _ = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(
                lifeAreaID: first.id,
                activityCategoryID: classified.id
            )
        )
        _ = try await actor.createFlexibleWorkBlock(
            ScheduleTestSupport.blockDraft(activityCategoryID: unassigned.id)
        )
        await expectScheduleError(.scheduleCategoryLifeAreaMismatch) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    lifeAreaID: second.id,
                    activityCategoryID: classified.id
                )
            )
        }
        await expectScheduleError(.scheduleCategoryLifeAreaMismatch) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(activityCategoryID: classified.id)
            )
        }
        await expectScheduleError(.scheduleCategoryLifeAreaMismatch) {
            _ = try await actor.createFlexibleWorkBlock(
                ScheduleTestSupport.blockDraft(
                    lifeAreaID: first.id,
                    activityCategoryID: unassigned.id
                )
            )
        }
    }
}
