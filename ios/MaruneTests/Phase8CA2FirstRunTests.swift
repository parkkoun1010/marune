import Foundation
import SwiftData
import Testing
@testable import Marune

@Suite("Phase 8C-A.2 deterministic guided first run")
struct Phase8CA2FirstRunTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_000_000)

    @Test("conversation is deterministic and has no write effect before review confirmation")
    func deterministicManualConversation() throws {
        var first = FirstRunConversationDirector()
        var second = FirstRunConversationDirector()
        let inputs: [FirstRunInput] = [
            .chooseExperience(.plansButBreak),
            .continueFromReflection,
            .acceptPromise,
            .chooseAcquisition(.manual),
            .confirmSleep([try sleep(mask: 0x7f)]),
            .chooseAddFixedCommitment(false),
            .chooseAddDailyPattern(false),
        ]
        for input in inputs {
            let lhs = try first.send(input)
            let rhs = try second.send(input)
            #expect(lhs == rhs)
            #expect(lhs.effects.isEmpty)
        }
        #expect(first.state.chapter == .realityReview)
        let confirmation = try first.send(.confirmReality)
        #expect(confirmation.effects.count == 1)
        guard case .confirmReality(let drafts) = confirmation.effects[0] else {
            Issue.record("Reality confirmation must be the only domain-write authority")
            return
        }
        #expect(drafts.count == 1)
    }

    @Test("Calendar and manual paths converge at typed Reality review")
    func acquisitionPathsConverge() throws {
        var director = FirstRunConversationDirector()
        _ = try director.send(.chooseExperience(.unsure))
        _ = try director.send(.continueFromReflection)
        _ = try director.send(.acceptPromise)
        _ = try director.send(.chooseAcquisition(.calendar))
        _ = try director.send(.calendarPermissionResolved(.denied))
        #expect(director.state.chapter == .sleepEditor)

        let facts = FirstRunKnownFacts(
            recurringPatterns: [try sleep(mask: 0x7f).value(id: UUID(), createdAt: now, updatedAt: now)],
            areas: [], projects: [], routines: [],
            hasScheduleReality: false, hasExecutionReality: false
        )
        var existing = FirstRunConversationDirector(knownFacts: facts)
        _ = try existing.send(.chooseExperience(.managesWell))
        _ = try existing.send(.continueFromReflection)
        _ = try existing.send(.acceptPromise)
        _ = try existing.send(.chooseAcquisition(.manual))
        #expect(existing.state.chapter == .fixedCommitmentPrompt)
    }

    @Test("resume checkpoints skip confirmed sections and completion creates no schedule effect")
    func resumeAndCompletion() throws {
        let facts = FirstRunKnownFacts(
            recurringPatterns: [],
            areas: [FirstRunExistingArea(id: UUID(), name: "건강")],
            projects: [], routines: [],
            hasScheduleReality: false, hasExecutionReality: false
        )
        let resumed = FirstRunConversationDirector(
            knownFacts: facts,
            checkpoint: .realityConfirmed
        )
        #expect(resumed.state.chapter == .lifeStructureReview)

        var ready = FirstRunConversationDirector(
            knownFacts: facts,
            checkpoint: .planningDirectionConfirmed
        )
        let result = try ready.send(.complete)
        #expect(result.effects == [.complete])
        #expect(result.effects.contains { effect in
            if case .confirmReality = effect { return true }
            if case .confirmLifeStructure = effect { return true }
            return false
        } == false)
    }

    @Test("illegal transition fails closed")
    func illegalTransition() {
        var director = FirstRunConversationDirector()
        #expect(throws: FirstRunDirectorError.self) {
            _ = try director.send(.confirmReality)
        }
    }

    @Test("Calendar mapper preserves explicit recurrence and marks unsupported rules")
    func calendarMapper() throws {
        let weekly = rawEvent(rule: EventKitRecurrenceRuleValue(
            frequency: .weekly,
            interval: 1,
            firstDayOfTheWeek: 2,
            daysOfTheWeek: [EventKitRecurrenceDayValue(dayOfTheWeek: 4, weekNumber: 0)]
        ))
        let monthly = rawEvent(rule: EventKitRecurrenceRuleValue(
            frequency: .monthly,
            interval: 1,
            firstDayOfTheWeek: 2,
            daysOfTheMonth: [1]
        ))
        let mapped = FirstRunCalendarEventMapper.map(
            [monthly, weekly],
            calendar: PlanningTestSupport.calendar()
        )
        #expect(mapped.count == 2)
        #expect(mapped.contains {
            if case .weekly(let days) = $0.recurrence { return days.contains(calendarWeekday: 4) }
            return false
        })
        #expect(mapped.contains { $0.recurrence == .unsupportedExplicit })
    }

    @Test("Calendar pattern drafts require an explicit supported recurrence")
    func calendarPatternDraftPolicy() throws {
        let weekly = FirstRunCalendarEventMapper.map(
            [rawEvent(rule: EventKitRecurrenceRuleValue(
                frequency: .weekly,
                interval: 1,
                firstDayOfTheWeek: 2,
                daysOfTheWeek: [EventKitRecurrenceDayValue(dayOfTheWeek: 4, weekNumber: 0)]
            ))],
            calendar: PlanningTestSupport.calendar()
        )[0]
        let oneTime = FirstRunCalendarEventMapper.map(
            [rawEvent(rules: [], identifier: "one-time")],
            calendar: PlanningTestSupport.calendar()
        )[0]
        let unsupported = FirstRunCalendarEventMapper.map(
            [rawEvent(rule: EventKitRecurrenceRuleValue(
                frequency: .monthly,
                interval: 1,
                firstDayOfTheWeek: 2,
                daysOfTheMonth: [1]
            ))],
            calendar: PlanningTestSupport.calendar()
        )[0]

        let draft = FirstRunCalendarPatternDraftBuilder.make(
            event: weekly,
            calendar: PlanningTestSupport.calendar()
        )
        #expect(draft?.weekdays.contains(calendarWeekday: 4) == true)
        #expect(draft?.origin == .calendarConfirmed)
        #expect(FirstRunCalendarPatternDraftBuilder.make(
            event: oneTime,
            calendar: PlanningTestSupport.calendar()
        ) == nil)
        #expect(FirstRunCalendarPatternDraftBuilder.make(
            event: unsupported,
            calendar: PlanningTestSupport.calendar()
        ) == nil)

        var draftState = FirstRunDraft()
        draftState.calendarEvents = [oneTime]
        draftState.selectedCalendarEventIDs = [oneTime.id]
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .calendarEventConfirmation,
            knownFacts: .empty,
            draft: draftState,
            checkpoint: .notStarted,
            failureCode: nil
        ))
        _ = try director.send(.editCurrentCalendarEventRecurrence)
        #expect(director.state.chapter == .calendarEventRecurrenceEditor)
        let manuallyConfirmed = try #require(FirstRunCalendarPatternDraftBuilder.make(
            event: oneTime,
            calendar: PlanningTestSupport.calendar(),
            confirmedWeekdays: RecurringWeekdaySet(bitmask: (1 << 1) | (1 << 3))
        ))
        _ = try director.send(.confirmCurrentCalendarEvent(manuallyConfirmed))
        #expect(director.state.draft.patternWrites == [manuallyConfirmed])
        #expect(director.state.chapter == .sleepEditor)
    }

    @Test("fixed travel and flexible protected life patterns stay typed and explicit")
    func recurringRealityQuestions() throws {
        var director = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .fixedCommitmentEditor,
            knownFacts: .empty,
            draft: FirstRunDraft(),
            checkpoint: .notStarted,
            failureCode: nil
        ))
        let fixed = RecurringTimePatternWriteValues(
            label: "수업",
            kind: .fixedCommitment,
            weekdays: try RecurringWeekdaySet(bitmask: (1 << 2) | (1 << 4)),
            timeShape: .fixed(startMinute: 9 * 60, durationMinutes: 180),
            treatment: .unavailable,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 0,
            travelAfterMinutes: 0,
            origin: .manual,
            provenance: nil
        )
        _ = try director.send(.prepareFixedCommitment(fixed))
        #expect(director.state.chapter == .fixedCommitmentTravel)
        _ = try director.send(.setFixedCommitmentTravelRequired(true))
        _ = try director.send(.setFixedCommitmentTravel(beforeMinutes: 20, afterMinutes: 15))
        #expect(director.state.draft.patternWrites.count == 1)
        #expect(director.state.draft.patternWrites[0].travelBeforeMinutes == 20)
        #expect(director.state.draft.patternWrites[0].travelAfterMinutes == 15)
        #expect(director.state.draft.patternWrites.contains { $0.kind == .transit } == false)

        _ = try director.send(.chooseAddFixedCommitment(false))
        _ = try director.send(.chooseAddDailyPattern(true))
        _ = try director.send(.chooseDailyPatternShape(.flexible))
        let flexible = RecurringTimePatternWriteValues(
            label: "저녁 식사",
            kind: .lifeMaintenance,
            weekdays: try RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60,
                windowLengthMinutes: 180,
                requiredProtectedMinutes: 45
            ),
            treatment: .protected,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 0,
            travelAfterMinutes: 0,
            origin: .manual,
            provenance: nil
        )
        _ = try director.send(.addDailyPattern(flexible))
        #expect(director.state.draft.patternWrites.last?.timeShape == flexible.timeShape)
        #expect(director.state.chapter == .dailyPatternPrompt)

        var fixedDraft = FirstRunDraft()
        fixedDraft.dailyPatternShape = .fixed
        var fixedDirector = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .dailyPatternEditor,
            knownFacts: .empty,
            draft: fixedDraft,
            checkpoint: .notStarted,
            failureCode: nil
        ))
        let fixedDaily = RecurringTimePatternWriteValues(
            label: "아침 식사",
            kind: .meal,
            weekdays: try RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .fixed(startMinute: 7 * 60, durationMinutes: 30),
            treatment: .protected,
            activeStartDateKey: nil,
            activeEndDateKey: nil,
            travelBeforeMinutes: 0,
            travelAfterMinutes: 0,
            origin: .manual,
            provenance: nil
        )
        _ = try fixedDirector.send(.addDailyPattern(fixedDaily))
        #expect(fixedDirector.state.draft.patternWrites == [fixedDaily])
        #expect(fixedDirector.state.chapter == .dailyPatternPrompt)

        var mismatchedDraft = FirstRunDraft()
        mismatchedDraft.dailyPatternShape = .fixed
        var mismatched = FirstRunConversationDirector(state: FirstRunConversationState(
            chapter: .dailyPatternEditor,
            knownFacts: .empty,
            draft: mismatchedDraft,
            checkpoint: .notStarted,
            failureCode: nil
        ))
        #expect(throws: FirstRunDirectorError.invalidSelection) {
            _ = try mismatched.send(.addDailyPattern(flexible))
        }
    }

    @Test("minimal user keeps all optional structure absent and reaches Ready in chapter order")
    func minimalLegalTransitionPath() throws {
        var director = FirstRunConversationDirector()
        #expect(director.state.draft.wakeMinute == nil)
        _ = try director.send(.chooseExperience(.unsure))
        #expect(director.state.chapter == .reflection)
        _ = try director.send(.continueFromReflection)
        _ = try director.send(.acceptPromise)
        _ = try director.send(.chooseAcquisition(.manual))
        _ = try director.send(.confirmSleep([try sleep(mask: 0x7f)]))
        _ = try director.send(.chooseAddFixedCommitment(false))
        _ = try director.send(.chooseAddDailyPattern(false))
        #expect(director.state.chapter == .realityReview)

        let reality = try director.send(.confirmReality)
        #expect(reality.effects.count == 1)
        let sleepValue = try sleep(mask: 0x7f).value(id: UUID(), createdAt: now, updatedAt: now)
        _ = try director.send(.realityCommitted(FirstRunKnownFacts(
            recurringPatterns: [sleepValue],
            areas: [], projects: [], routines: [],
            hasScheduleReality: false, hasExecutionReality: false
        )))
        #expect(director.state.chapter == .lifeArea)
        _ = try director.send(.setAreas([]))
        _ = try director.send(.setProject(nil))
        _ = try director.send(.setRoutine(nil))
        #expect(director.state.chapter == .lifeStructureReview)
        // Since step 1 S7 the life structure is the last confirmation: Ready follows it.
        let confirmed = try director.send(.confirmLifeStructure)
        #expect(confirmed.state.chapter == .ready)
        #expect(confirmed.state.checkpoint == .lifeStructureConfirmed)
        #expect(confirmed.effects == [.saveCheckpoint(.lifeStructureConfirmed)])
        #expect(director.state.draft.lifeStructure == FirstRunLifeStructureDraft())
        #expect(try director.send(.complete).effects == [.complete])
    }

    @Test("a device resumed after its life structure opens Ready, with nothing left to confirm")
    func resumeAfterTheLifeStructureOpensReady() throws {
        let areaID = UUID()
        var facts = FirstRunKnownFacts.empty
        facts.areas = [FirstRunExistingArea(id: areaID, name: "건강")]
        facts.routines = [FirstRunExistingRoutine(
            id: UUID(), title: "운동", lifeAreaID: areaID, targetOccurrencesPerWeek: 3,
            normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil
        )]
        // `.lifeStructureConfirmed` is where a device stopped at or inside the goal chapter.
        for checkpoint in [FirstRunCheckpoint.lifeStructureConfirmed, .planningDirectionConfirmed, .completed] {
            var resumed = FirstRunConversationDirector(knownFacts: facts, checkpoint: checkpoint)
            #expect(resumed.state.chapter == .ready, "\(checkpoint)")
            #expect(resumed.state.checkpoint == checkpoint, "\(checkpoint)")
            #expect(try resumed.send(.complete).effects == [.complete], "\(checkpoint)")
        }
        // The earlier checkpoints resume where they did.
        #expect(FirstRunConversationDirector(knownFacts: facts, checkpoint: .realityConfirmed)
            .state.chapter == .lifeStructureReview)
        #expect(FirstRunConversationDirector(knownFacts: .empty, checkpoint: .realityConfirmed)
            .state.chapter == .lifeArea)
        #expect(FirstRunConversationDirector(knownFacts: facts, checkpoint: .notStarted)
            .state.chapter == .introduction)
    }

    private func sleep(mask: Int) throws -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: "수면", kind: .sleep, weekdays: try RecurringWeekdaySet(bitmask: mask),
            timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
        )
    }

    private func rawEvent(rule: EventKitRecurrenceRuleValue) -> EventKitRawEvent {
        rawEvent(rules: [rule], identifier: rule.frequency.rawValue)
    }

    private func rawEvent(
        rules: [EventKitRecurrenceRuleValue],
        identifier: String
    ) -> EventKitRawEvent {
        EventKitRawEvent(
            calendarIdentifier: "fixture", calendarTitle: "Fixture",
            sourceIdentifier: "local", sourceTitle: "Local", sourceTypeRaw: "local",
            calendarTypeRaw: "local", calendarItemIdentifier: identifier,
            externalIdentifier: nil, occurrenceDate: now, title: "반복 일정",
            notes: nil, location: nil, urlString: nil,
            start: now, end: now.addingTimeInterval(3600), timeZoneIdentifier: "Asia/Seoul",
            isAllDay: false, availabilityRaw: "busy", statusRaw: "confirmed",
            isDetached: false, lastModifiedDate: now, recurrenceRules: rules
        )
    }
}

@MainActor
@Suite("Phase 8C-A.2 confirmed write authority")
struct Phase8CA2FirstRunAuthorityTests {
    private let now = Date(timeIntervalSinceReferenceDate: 810_000_000)

    @Test("checkpoint progress is monotonic and completion is preference-only")
    func checkpointProgress() {
        let suiteName = "Phase8CA2FirstRunProgressTests"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let progress = FirstRunProgressStore(defaults: defaults)
        #expect(progress.checkpoint == .notStarted)
        progress.save(.lifeStructureConfirmed)
        progress.save(.realityConfirmed)
        #expect(progress.checkpoint == .lifeStructureConfirmed)
        #expect(progress.isCompleted == false)
        progress.save(.completed)
        #expect(progress.isCompleted)
        #expect(defaults.integer(forKey: "marune.firstRun.v1.checkpoint") == FirstRunCheckpoint.completed.rawValue)
    }

    @Test("confirmed Reality is idempotent and creates no schedule records")
    func realityConfirmation() async throws {
        let persistence = try PersistenceController.preview()
        let value = RecurringTimePatternWriteValues(
            label: "수면", kind: .sleep, weekdays: try RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 480),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
        )
        _ = try await persistence.planningOwner.confirmFirstRunReality([value], at: now)
        _ = try await persistence.planningOwner.confirmFirstRunReality([value], at: now.addingTimeInterval(1))

        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<RecurringTimePattern>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ProjectWorkBlock>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<RoutineOccurrence>()) == 0)
    }

    @Test("confirmed Reality removes semantic duplicates inside the same batch")
    func realityConfirmationDeduplicatesSameBatch() async throws {
        let persistence = try PersistenceController.preview()
        let value = RecurringTimePatternWriteValues(
            label: "수면", kind: .sleep, weekdays: try RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 480),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
        )

        _ = try await persistence.planningOwner.confirmFirstRunReality(
            [value, value], at: now
        )

        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<RecurringTimePattern>()) == 1)
    }

    @Test("confirmed life structure is idempotent and Routine duration stays nil")
    func lifeStructureConfirmation() async throws {
        let persistence = try PersistenceController.preview()
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: "heart")],
            projects: [FirstRunProjectDraft(
                id: "project", title: "실기기 검증", areaDraftID: "health", existingAreaID: nil
            )],
            routines: [FirstRunRoutineDraft(
                id: "routine", title: "운동", target: .band(minimum: 2, desired: 3),
                areaDraftID: "health", existingAreaID: nil
            )]
        )
        let first = try await persistence.planningOwner.confirmFirstRunLifeStructure(draft, at: now)
        let second = try await persistence.planningOwner.confirmFirstRunLifeStructure(
            draft,
            at: now.addingTimeInterval(1)
        )
        #expect(first.0.insertedAreas == 1)
        #expect(first.0.insertedProjects == 1)
        #expect(first.0.insertedRoutines == 1)
        #expect(second.0.insertedAreas == 0)
        #expect(second.0.insertedProjects == 0)
        #expect(second.0.insertedRoutines == 0)

        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<LifeArea>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 1)
        let routines = try context.fetch(FetchDescriptor<Routine>())
        #expect(routines.count == 1)
        #expect(routines[0].targetOccurrencesPerWeek == 3)
        #expect(routines[0].normalMinutes == nil)
        #expect(routines[0].reducedMinutes == nil)
        #expect(routines[0].minimumMinutes == nil)
        #expect(try context.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        // Its 최소 is stored once (step 1 S7).
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 1)
    }

    @Test("unassociated Project and Routine are rejected without implicit Area assignment")
    func noImplicitAreaAssociation() async throws {
        let persistence = try PersistenceController.preview()
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: "heart")],
            projects: [FirstRunProjectDraft(
                id: "project", title: "독립 목표", areaDraftID: nil, existingAreaID: nil
            )],
            routines: [FirstRunRoutineDraft(
                id: "routine", title: "독립 루틴", target: .desired(2),
                areaDraftID: nil, existingAreaID: nil
            )]
        )
        await #expect(throws: FirstRunAuthorityError.self) {
            _ = try await persistence.planningOwner.confirmFirstRunLifeStructure(draft, at: now)
        }
        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<LifeArea>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Routine>()) == 0)
    }

    @Test("life structure authority deduplicates semantic collisions inside one confirmation batch")
    func lifeStructureConfirmationDeduplicatesSameBatch() async throws {
        let persistence = try PersistenceController.preview()
        let draft = FirstRunLifeStructureDraft(
            areas: [
                FirstRunAreaDraft(id: "health-a", name: "건강", symbolName: "heart"),
                FirstRunAreaDraft(id: "health-b", name: " 건강 ", symbolName: nil),
            ],
            projects: [
                FirstRunProjectDraft(
                    id: "project-a", title: "10km 완주",
                    areaDraftID: "health-a", existingAreaID: nil
                ),
                FirstRunProjectDraft(
                    id: "project-b", title: " 10KM 완주 ",
                    areaDraftID: "health-b", existingAreaID: nil
                ),
            ],
            routines: [
                FirstRunRoutineDraft(
                    id: "routine-a", title: "운동", target: .desired(3),
                    areaDraftID: "health-a", existingAreaID: nil
                ),
                FirstRunRoutineDraft(
                    id: "routine-b", title: " 운동 ", target: .desired(3),
                    areaDraftID: "health-b", existingAreaID: nil
                ),
            ]
        )

        let (receipt, _) = try await persistence.planningOwner.confirmFirstRunLifeStructure(
            draft, at: now
        )
        #expect(receipt.insertedAreas == 1)
        #expect(receipt.insertedProjects == 1)
        #expect(receipt.insertedRoutines == 1)
        #expect(receipt.areaIDsByDraftID["health-a"] == receipt.areaIDsByDraftID["health-b"])
        #expect(receipt.projectIDsByDraftID["project-a"] == receipt.projectIDsByDraftID["project-b"])
        #expect(receipt.routineIDsByDraftID["routine-a"] == receipt.routineIDsByDraftID["routine-b"])

        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<LifeArea>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 1)
        #expect(try context.fetchCount(FetchDescriptor<Routine>()) == 1)
    }

    @Test("a routine's 최소 is stored with the life structure as 관리 stores it, and 관리 and the weekly list read 유지 · 최소 N")
    func routineMinimumIsStoredWithTheLifeStructure() async throws {
        let persistence = try PersistenceController.preview()
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: "heart")],
            projects: [FirstRunProjectDraft(
                id: "race", title: "10km 완주", areaDraftID: "health", existingAreaID: nil
            )],
            routines: [
                FirstRunRoutineDraft(
                    id: "exercise", title: "운동", target: .band(minimum: 2, desired: 4),
                    areaDraftID: "health", existingAreaID: nil
                ),
                FirstRunRoutineDraft(
                    id: "reading", title: "독서", target: .band(minimum: 1, desired: 3),
                    areaDraftID: "health", existingAreaID: nil
                ),
            ]
        )
        let (receipt, _) = try await persistence.planningOwner.confirmFirstRunLifeStructure(draft, at: now)
        let exercise = try #require(receipt.routineIDsByDraftID["exercise"])
        let reading = try #require(receipt.routineIDsByDraftID["reading"])

        // The row 관리's routine editor writes for 유지 with a 최소 (step 1 S6): a band with no level
        // of its own, so the level stays the routine's pace, 유지.
        let row = try #require(try await storedDefaultRow(of: .routine(routineID: exercise), in: persistence))
        #expect(row.policy == CommitmentPolicy(
            strength: .intended, role: .unspecified, horizon: .weekly,
            allocationTarget: .band(try AllocationTargetBand(
                minimum: .occurrences(2), desired: .occurrences(4)
            ))
        ))
        #expect(row.intentSource == .explicitPersistent)
        #expect(row.scope == .persistent)
        let managed = try PersistenceController.preview()
        let managedArea = try LifeAreaInvariantTestSupport.insertActiveArea(in: managed.container.mainContext)
        let managedID = try await managed.planningOwner.createRoutine(
            values: RoutineWriteValues(
                title: "운동", notes: nil, paceState: .maintenance,
                normalMinutes: nil, reducedMinutes: nil, minimumMinutes: nil,
                targetOccurrencesPerWeek: 4, lifeAreaID: managedArea.id, activityCategoryID: nil
            ),
            planningDefault: PlanningDefaultValues(level: .maintain, minimum: 2),
            at: now
        ).id
        let managedRow = try #require(try await storedDefaultRow(of: .routine(routineID: managedID), in: managed))
        #expect(row.policy == managedRow.policy)
        #expect(row.intentSource == managedRow.intentSource)
        #expect(row.scope == managedRow.scope)

        // Two rows, the two 최소, and nothing for the 카테고리 or the project.
        let rows = try await storedRows(persistence)
        #expect(rows.count == 2)
        #expect(Set(rows.map(\.commitmentSource)) == [.routine(routineID: exercise), .routine(routineID: reading)])
        // One confirmation: the items' Trust event, then one batch with both rows.
        let batches = try await intentBatches(persistence)
        #expect(batches.count == 1)
        #expect(Set(batches.first?.mutations.map(\.source.id) ?? []) == [exercise, reading])

        // 관리 › 루틴 reads 유지 · 최소 2.
        let context = persistence.container.mainContext
        let routines = RoutineListViewModel(context: context, owner: persistence.planningOwner)
        let stored = try #require(routines.activeRoutines.first { $0.id == exercise })
        #expect(stored.paceState == .maintenance)
        #expect(stored.targetOccurrencesPerWeek == 4)
        #expect(routines.level(of: stored) == .maintain)
        #expect(routines.draft(for: stored).level == .maintain)
        #expect(routines.draft(for: stored).minimumOccurrences == 2)
        let defaults = try PlanningDefaultReader.rows(of: .routine, in: context)
        #expect(PlanningDefaultReader.routine(
            pace: stored.paceState, target: stored.targetOccurrencesPerWeek, row: defaults[exercise]
        ) == RoutinePlanningDefault(level: .maintain, minimum: 2))

        // The weekly list starts from it, as its default and not as a value for this week.
        let calendar = PlanningTestSupport.calendar()
        let list = try WeeklyPlanListBuilder(calendar: calendar).build(
            try await persistence.planningOwner.weeklyPlanListSource(
                now: now, week: PlanningWeek(calendar: calendar).overridePeriod(now: now)
            )
        )
        let listed = try #require(list.row("운동"))
        #expect(listed.level == .maintain)
        #expect(listed.minimum == 2)
        #expect(listed.amount == 4)
        #expect(listed.defaultWeek == listed.week)
        #expect(!listed.isThisWeekOnly)
        #expect(list.row("독서")?.minimum == 1)
        #expect(try ModelContext(persistence.container).fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
    }

    @Test("a routine without a 최소, a project, and a 카테고리 get no planning row")
    func noRowWithoutAMinimum() async throws {
        let persistence = try PersistenceController.preview()
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "work", name: "일·커리어", symbolName: "briefcase")],
            projects: [FirstRunProjectDraft(
                id: "portfolio", title: "포트폴리오", areaDraftID: "work", existingAreaID: nil
            )],
            routines: [FirstRunRoutineDraft(
                id: "english", title: "영어", target: .desired(3),
                areaDraftID: "work", existingAreaID: nil
            )]
        )
        let (receipt, _) = try await persistence.planningOwner.confirmFirstRunLifeStructure(draft, at: now)

        #expect(receipt.insertedRoutines == 1)
        #expect(try await storedRows(persistence).isEmpty)
        #expect(try await intentBatches(persistence).isEmpty)
        // New items start at 유지.
        let context = ModelContext(persistence.container)
        #expect(try context.fetch(FetchDescriptor<Routine>()).map(\.paceState) == [.maintenance])
        #expect(try context.fetch(FetchDescriptor<Project>()).map(\.classification) == [.maintenance])
    }

    @Test("a life structure that fails to save writes nothing: no 카테고리, project, routine, row, or Trust event")
    func failedLifeStructureSaveWritesNothing() async throws {
        let persistence = try PersistenceController.preview()
        let failing = ScheduleStoreActor(
            modelContainer: persistence.container,
            beforeSave: { throw InjectedFirstRunSaveFailure() }
        )
        let draft = FirstRunLifeStructureDraft(
            areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: "heart")],
            projects: [FirstRunProjectDraft(
                id: "race", title: "10km 완주", areaDraftID: "health", existingAreaID: nil
            )],
            routines: [FirstRunRoutineDraft(
                id: "exercise", title: "운동", target: .band(minimum: 2, desired: 3),
                areaDraftID: "health", existingAreaID: nil
            )]
        )

        await #expect(throws: InjectedFirstRunSaveFailure.self) {
            _ = try await failing.confirmFirstRunLifeStructure(draft, at: now)
        }

        let context = ModelContext(persistence.container)
        #expect(try context.fetchCount(FetchDescriptor<LifeArea>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Project>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<Routine>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>()) == 0)
        #expect(try context.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)

        // The same confirmation saves in full afterwards.
        let (receipt, _) = try await persistence.planningOwner.confirmFirstRunLifeStructure(draft, at: now)
        let exercise = try #require(receipt.routineIDsByDraftID["exercise"])
        #expect(try await storedDefaultRow(of: .routine(routineID: exercise), in: persistence) != nil)
    }

    @Test("two drafts of one routine in one confirmation store its 최소 once, from the draft that makes it")
    func sameBatchRoutineDraftsStoreOneRow() async throws {
        // Both drafts carry the same 최소: one routine, one row.
        let duplicates = try PersistenceController.preview()
        let (twice, _) = try await duplicates.planningOwner.confirmFirstRunLifeStructure(
            FirstRunLifeStructureDraft(
                areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)],
                routines: [
                    FirstRunRoutineDraft(
                        id: "exercise-a", title: "운동", target: .band(minimum: 3, desired: 4),
                        areaDraftID: "health", existingAreaID: nil
                    ),
                    FirstRunRoutineDraft(
                        id: "exercise-b", title: " 운동 ", target: .band(minimum: 3, desired: 4),
                        areaDraftID: "health", existingAreaID: nil
                    ),
                ]
            ),
            at: now
        )
        let routineID = try #require(twice.routineIDsByDraftID["exercise-a"])
        #expect(twice.routineIDsByDraftID["exercise-b"] == routineID)
        #expect(try await storedRows(duplicates).map(\.commitmentSource) == [.routine(routineID: routineID)])

        // The draft that makes the routine has no 최소, so neither has the routine: the authority
        // takes the first draft in its order, as it does for the weekly target.
        let aliases = try PersistenceController.preview()
        let (aliased, _) = try await aliases.planningOwner.confirmFirstRunLifeStructure(
            FirstRunLifeStructureDraft(
                areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)],
                routines: [
                    FirstRunRoutineDraft(
                        id: "b-alias", title: " 운동 ", target: .band(minimum: 3, desired: 4),
                        areaDraftID: "health", existingAreaID: nil
                    ),
                    FirstRunRoutineDraft(
                        id: "a-canonical", title: "운동", target: .desired(2),
                        areaDraftID: "health", existingAreaID: nil
                    ),
                ]
            ),
            at: now
        )
        #expect(aliased.insertedRoutines == 1)
        #expect(try ModelContext(aliases.container).fetch(FetchDescriptor<Routine>())
            .map(\.targetOccurrencesPerWeek) == [2])
        #expect(try await storedRows(aliases).isEmpty)
    }

    @Test("a draft that names a routine already stored leaves that routine and its default as they are")
    func storedRoutineKeepsItsDefault() async throws {
        let persistence = try PersistenceController.preview()
        let (first, _) = try await persistence.planningOwner.confirmFirstRunLifeStructure(
            FirstRunLifeStructureDraft(
                areas: [FirstRunAreaDraft(id: "health", name: "건강", symbolName: nil)],
                routines: [FirstRunRoutineDraft(
                    id: "exercise", title: "운동", target: .desired(3),
                    areaDraftID: "health", existingAreaID: nil
                )]
            ),
            at: now
        )
        let routineID = try #require(first.routineIDsByDraftID["exercise"])
        let areaID = try #require(first.areaIDsByDraftID["health"])
        // 관리 has since made it 집중.
        try await persistence.planningOwner.updatePlanningDefault(
            source: .routine(routineID: routineID), level: .focus, amount: 3, minimum: nil,
            at: now.addingTimeInterval(60)
        )

        let (again, _) = try await persistence.planningOwner.confirmFirstRunLifeStructure(
            FirstRunLifeStructureDraft(routines: [FirstRunRoutineDraft(
                id: "exercise-again", title: "운동", target: .band(minimum: 1, desired: 5),
                areaDraftID: nil, existingAreaID: areaID
            )]),
            at: now.addingTimeInterval(120)
        )

        #expect(again.routineIDsByDraftID["exercise-again"] == routineID)
        #expect(again.insertedRoutines == 0)
        let routine = try #require(try ModelContext(persistence.container).fetch(FetchDescriptor<Routine>()).first)
        #expect(routine.paceState == .frontline)
        #expect(routine.targetOccurrencesPerWeek == 3)
        #expect(try await storedRows(persistence).isEmpty)
    }

    @Test("a device stopped after its life structure opens Ready, and the rows an older First Run stored stay as they were")
    func resumedDeviceLeavesOlderRowsAlone() async throws {
        let persistence = try PersistenceController.preview()
        let calendar = PlanningTestSupport.calendar()
        let (receipt, _) = try await persistence.planningOwner.confirmFirstRunLifeStructure(
            FirstRunLifeStructureDraft(
                areas: [FirstRunAreaDraft(id: "work", name: "일·커리어", symbolName: "briefcase")],
                projects: [FirstRunProjectDraft(
                    id: "portfolio", title: "포트폴리오", areaDraftID: "work", existingAreaID: nil
                )],
                routines: [FirstRunRoutineDraft(
                    id: "english", title: "영어", target: .desired(3),
                    areaDraftID: "work", existingAreaID: nil
                )]
            ),
            at: now
        )
        // What the goal step of an older build stored: a 카테고리 goal for that week, and 계속 for a
        // project and for a routine with its count.
        let week = MaruneWeekSemantics.interval(containing: now, calendar: calendar)
        let older = [
            try ConfirmedCommitmentIntent(
                commitmentSource: .lifeArea(lifeAreaID: try #require(receipt.areaIDsByDraftID["work"])),
                policy: CommitmentPolicy(strength: .intended, role: .focus, horizon: .weekly, allocationTarget: .none),
                intentSource: .horizonOverride,
                scope: .horizonOverride(week)
            ),
            try ConfirmedCommitmentIntent(
                commitmentSource: .project(projectID: try #require(receipt.projectIDsByDraftID["portfolio"])),
                policy: CommitmentPolicy(strength: .intended, role: .maintain, horizon: .weekly, allocationTarget: .none),
                intentSource: .explicitPersistent,
                scope: .persistent
            ),
            try ConfirmedCommitmentIntent(
                commitmentSource: .routine(routineID: try #require(receipt.routineIDsByDraftID["english"])),
                policy: CommitmentPolicy(
                    strength: .intended, role: .maintain, horizon: .weekly,
                    allocationTarget: .desired(try .occurrences(3))
                ),
                intentSource: .explicitPersistent,
                scope: .persistent
            ),
        ]
        _ = try await persistence.planningOwner.apply(batch: ConfirmedIntentMutationBatch(
            mutations: try older.map {
                .upsert(try ValidatedConfirmedIntent(intent: $0, confirmationOrigin: .structuredUI, confirmedAt: now))
            }
        ))
        let rowsBefore = try storedRowRecords(persistence)
        let trustBefore = try ModelContext(persistence.container).fetchCount(FetchDescriptor<PlanningTrustEvent>())
        #expect(rowsBefore.count == 3)

        let suiteName = "Phase8CA2FirstRunResume-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let progress = FirstRunProgressStore(defaults: defaults)
        progress.save(.lifeStructureConfirmed)
        let source = FirstRunDataSource.live(
            store: persistence.planningOwner,
            eventAccess: FirstRunCalendarAccessStub(),
            calendar: calendar
        )
        let coordinator = FirstRunCoordinator(
            knownFacts: try await source.loadKnownFacts(),
            checkpoint: progress.checkpoint,
            dataSource: source,
            progress: progress,
            now: { self.now }
        )
        #expect(coordinator.state.chapter == .ready)

        coordinator.send(.complete)
        for _ in 0 ..< 100 where !coordinator.didComplete {
            await Task.yield()
        }

        #expect(coordinator.didComplete)
        #expect(progress.isCompleted)
        #expect(try storedRowRecords(persistence) == rowsBefore)
        #expect(try ModelContext(persistence.container).fetchCount(FetchDescriptor<PlanningTrustEvent>()) == trustBefore)
    }

    @Test("Ready is write-zero and the same isolated store survives relaunch")
    func readyIsWriteZeroAndSameStoreSurvivesRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "MarunePhase8CA2Continuity-\(UUID().uuidString)",
            isDirectory: true
        )
        let storeURL = directory.appendingPathComponent("Marune.store")
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true
        )
        defer { try? FileManager.default.removeItem(at: directory) }

        let suiteName = "Phase8CA2Continuity-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        var exerciseID = UUID()

        do {
            let persistence = try PersistenceController.temporaryDisk(at: storeURL)
            let source = FirstRunDataSource.live(
                store: persistence.planningOwner,
                eventAccess: FirstRunCalendarAccessStub(),
                calendar: PlanningTestSupport.calendar()
            )
            let allDays = try RecurringWeekdaySet(bitmask: 0x7f)
            let mondayWednesday = try RecurringWeekdaySet(bitmask: 0b0001010)
            _ = try await source.confirmReality([
                RecurringTimePatternWriteValues(
                    label: "수면", kind: .sleep, weekdays: allDays,
                    timeShape: .fixed(startMinute: 60, durationMinutes: 420),
                    treatment: .unavailable, activeStartDateKey: nil,
                    activeEndDateKey: nil, travelBeforeMinutes: 0,
                    travelAfterMinutes: 0, origin: .manual, provenance: nil
                ),
                RecurringTimePatternWriteValues(
                    label: "테스트 수업", kind: .fixedCommitment,
                    weekdays: mondayWednesday,
                    timeShape: .fixed(startMinute: 14 * 60, durationMinutes: 180),
                    treatment: .unavailable, activeStartDateKey: nil,
                    activeEndDateKey: nil, travelBeforeMinutes: 40,
                    travelAfterMinutes: 40, origin: .manual, provenance: nil
                ),
                RecurringTimePatternWriteValues(
                    label: "저녁", kind: .meal, weekdays: allDays,
                    timeShape: .flexibleProtected(
                        windowStartMinute: 18 * 60 + 30,
                        windowLengthMinutes: 90,
                        requiredProtectedMinutes: 60
                    ),
                    treatment: .protected, activeStartDateKey: nil,
                    activeEndDateKey: nil, travelBeforeMinutes: 0,
                    travelAfterMinutes: 0, origin: .manual, provenance: nil
                ),
            ], now)

            let structure = FirstRunLifeStructureDraft(
                areas: [
                    FirstRunAreaDraft(id: "career", name: "커리어", symbolName: "briefcase"),
                    FirstRunAreaDraft(id: "health", name: "건강", symbolName: "heart"),
                ],
                projects: [FirstRunProjectDraft(
                    id: "portfolio", title: "포트폴리오 완성",
                    areaDraftID: "career", existingAreaID: nil
                )],
                routines: [FirstRunRoutineDraft(
                    id: "exercise", title: "운동", target: .band(minimum: 2, desired: 4),
                    areaDraftID: "health", existingAreaID: nil
                )]
            )
            let (receipt, knownFacts) = try await source.confirmLifeStructure(structure, now)
            exerciseID = try #require(receipt.routineIDsByDraftID["exercise"])

            let context = ModelContext(persistence.container)
            let before = ReadySemanticCounts(context: context)
            let progress = FirstRunProgressStore(defaults: defaults)
            // Since step 1 S7, Ready follows the life structure, the last checkpoint saved.
            progress.save(.lifeStructureConfirmed)
            let coordinator = FirstRunCoordinator(
                knownFacts: knownFacts,
                checkpoint: .lifeStructureConfirmed,
                dataSource: source,
                progress: progress,
                now: { self.now }
            )
            #expect(coordinator.state.chapter == .ready)

            coordinator.send(.complete)
            for _ in 0 ..< 100 where !coordinator.didComplete {
                await Task.yield()
            }

            #expect(coordinator.didComplete)
            #expect(progress.isCompleted)
            #expect(ReadySemanticCounts(context: context) == before)
            #expect(before.recurringPatterns == 3)
            #expect(before.lifeAreas == 2)
            #expect(before.projects == 1)
            #expect(before.routines == 1)
            #expect(before.planningIntents == 1)
            #expect(before.scheduledBlocks == 0)
            #expect(before.executionRecords == 0)
            #expect(before.executionSessions == 0)
        }

        let reopened = try PersistenceController.temporaryDisk(at: storeURL)
        let facts = try await reopened.planningOwner.firstRunKnownFacts()
        #expect(facts.recurringPatterns.map(\.label).sorted() == ["수면", "저녁", "테스트 수업"])
        #expect(facts.areas.map(\.name).sorted() == ["건강", "커리어"])
        #expect(facts.projects.map(\.title) == ["포트폴리오 완성"])
        #expect(facts.routines.map(\.title) == ["운동"])
        #expect(facts.routines.first?.targetOccurrencesPerWeek == 4)
        #expect(facts.routines.first?.normalMinutes == nil)
        // The routine's 최소 is its default after relaunch, the one planning row First Run stored.
        let row = try #require(try await storedDefaultRow(of: .routine(routineID: exerciseID), in: reopened))
        #expect(row.policy.allocationTarget == .band(try AllocationTargetBand(
            minimum: .occurrences(2), desired: .occurrences(4)
        )))
        #expect(try await storedRows(reopened).count == 1)
        #expect(!facts.hasScheduleReality)
        #expect(!facts.hasExecutionReality)
        #expect(FirstRunProgressStore(defaults: defaults).isCompleted)
    }

    /// Every stored planning row, decoded.
    private func storedRows(_ persistence: PersistenceController) async throws -> [ConfirmedCommitmentIntent] {
        try await persistence.planningOwner.phase7FConfirmedIntentSnapshots(limit: 1_000).map(\.intent)
    }

    /// The intent batches the Trust ledger recorded, oldest first.
    private func intentBatches(_ persistence: PersistenceController) async throws -> [PlanningTrustIntentBatchPayload] {
        let page = try await persistence.planningOwner.fetchPlanningTrustEvents(limit: 200)
        return page.events.sorted { $0.localOrdinal < $1.localOrdinal }.compactMap { event in
            guard case .valid(.intentBatch(let batch)) = event.decoded else { return nil }
            return batch
        }
    }

    /// Every stored planning row field by field, to show that nothing of one changed.
    private func storedRowRecords(_ persistence: PersistenceController) throws -> [String] {
        try ModelContext(persistence.container).fetch(FetchDescriptor<ConfirmedPlanningIntent>()).map {
            [
                $0.id.uuidString, $0.sourceKindRaw, $0.sourceStableID.uuidString, $0.scopeRaw,
                String(describing: $0.effectiveStart), String(describing: $0.effectiveEnd),
                $0.strengthRaw, $0.roleRaw, $0.targetModeRaw, String(describing: $0.targetUnitRaw),
                String(describing: $0.minimumValue), String(describing: $0.desiredValue),
                $0.targetHorizonRaw, String(describing: $0.targetUntil), $0.confirmationOriginRaw,
                String(describing: $0.confirmedAt), String(describing: $0.createdAt),
                String(describing: $0.updatedAt),
            ].joined(separator: "|")
        }.sorted()
    }
}

private struct InjectedFirstRunSaveFailure: Error {}

@MainActor
private struct ReadySemanticCounts: Equatable {
    let recurringPatterns: Int
    let lifeAreas: Int
    let projects: Int
    let routines: Int
    let planningIntents: Int
    let scheduledBlocks: Int
    let executionRecords: Int
    let executionSessions: Int
    let trustEvents: Int

    init(context: ModelContext) {
        recurringPatterns = (try? context.fetchCount(FetchDescriptor<RecurringTimePattern>())) ?? -1
        lifeAreas = (try? context.fetchCount(FetchDescriptor<LifeArea>())) ?? -1
        projects = (try? context.fetchCount(FetchDescriptor<Project>())) ?? -1
        routines = (try? context.fetchCount(FetchDescriptor<Routine>())) ?? -1
        planningIntents = (try? context.fetchCount(FetchDescriptor<ConfirmedPlanningIntent>())) ?? -1
        scheduledBlocks = (try? context.fetchCount(FetchDescriptor<ScheduledBlock>())) ?? -1
        executionRecords = (try? context.fetchCount(FetchDescriptor<ExecutionRecord>())) ?? -1
        executionSessions = (try? context.fetchCount(FetchDescriptor<ExecutionSession>())) ?? -1
        trustEvents = (try? context.fetchCount(FetchDescriptor<PlanningTrustEvent>())) ?? -1
    }
}

private struct FirstRunCalendarAccessStub: CalendarEventAccessing {
    func authorizationStatus() async -> CalendarEventAuthorizationStatus { .denied }
    func requestFullAccess() async throws -> CalendarEventAuthorizationStatus { .denied }
    func fetchCalendars() async throws -> [CalendarDescriptor] { [] }
    func fetchEvents(in request: CalendarEventFetchRequest) async throws -> CalendarEventFetchResult {
        CalendarEventFetchResult(events: [], unreadable: 0)
    }
}
