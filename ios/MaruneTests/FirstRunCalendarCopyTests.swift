import Foundation
import SwiftData
import Testing
@testable import Marune

/// 2026-12-02, slice 7 of the Apple copy-once plan (`docs/APPLE_COPY_ONCE_PLAN.md`): First Run copies
/// the calendars it read, after its life structure. EventKit is a fake, and the store an in-memory one.
private enum CopyFixture {
    static let seoul = TimeZone(identifier: "Asia/Seoul")!

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = seoul
        return calendar
    }

    /// Wednesday 2 December 2026, 09:00, in the week that started on Monday 30 November.
    static let now = at(2026, 12, 2, 9)

    static func at(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second
        ))!
    }

    static func event(
        _ title: String,
        calendar: String,
        item: String,
        from start: Date,
        to end: Date,
        allDay: Bool = false,
        repeats: Bool = false
    ) -> EventKitRawEvent {
        EventKitRawEvent(
            calendarIdentifier: calendar,
            calendarTitle: calendar,
            sourceIdentifier: "source",
            sourceTitle: "iCloud",
            sourceTypeRaw: "calDAV",
            calendarTypeRaw: "calDAV",
            calendarItemIdentifier: item,
            externalIdentifier: "ext-\(item)",
            occurrenceDate: start,
            title: title,
            notes: nil,
            location: nil,
            urlString: nil,
            start: start,
            end: end,
            timeZoneIdentifier: nil,
            isAllDay: allDay,
            availabilityRaw: "busy",
            statusRaw: "confirmed",
            isDetached: false,
            lastModifiedDate: nil,
            recurrenceRules: repeats
                ? [EventKitRecurrenceRuleValue(frequency: .weekly, interval: 1, firstDayOfTheWeek: 0)]
                : []
        )
    }

    /// The lab repeats on Tuesdays, and First Run makes it a 보호 일정.
    static let labs: [EventKitRawEvent] = [1, 8, 15].map { day in
        event("연구실", calendar: "school", item: "item-lab",
              from: at(2026, 12, day, 14), to: at(2026, 12, day, 17), repeats: true)
    }

    /// The study group repeats on Fridays and is not ticked, so each of its dates is an 일정.
    static let events: [EventKitRawEvent] = labs + [
        event("팀 회의", calendar: "school", item: "item-meeting",
              from: at(2026, 12, 3, 10), to: at(2026, 12, 3, 11)),
        event("영어 스터디", calendar: "school", item: "item-study",
              from: at(2026, 12, 4, 19), to: at(2026, 12, 4, 20), repeats: true),
        event("영어 스터디", calendar: "school", item: "item-study",
              from: at(2026, 12, 11, 19), to: at(2026, 12, 11, 20), repeats: true),
        event("가족 저녁", calendar: "home", item: "item-dinner",
              from: at(2026, 12, 5, 19), to: at(2026, 12, 5, 21)),
        // All day on the 12th and 13th.
        event("제주 여행", calendar: "home", item: "item-trip",
              from: at(2026, 12, 12), to: at(2026, 12, 13, 23, 59, 59), allDay: true),
    ]

    static var sleep: RecurringTimePatternWriteValues {
        get throws {
            RecurringTimePatternWriteValues(
                label: "수면", kind: .sleep, weekdays: try RecurringWeekdaySet(bitmask: 0x7f),
                timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60),
                treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
                travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
            )
        }
    }
}

@Suite("First Run copies the calendars it read")
@MainActor
struct FirstRunCalendarCopyTests {
    @Test("A series ticked as a 보호 일정 in First Run is not copied, and the rest land in the 카테고리 chosen for their calendar")
    func protectedSeriesIsNotCopied() async throws {
        let persistence = try PersistenceController.preview()
        let store = persistence.planningOwner
        let access = FakeCalendarEventAccess(
            calendars: [
                try CalendarImportTestSupport.descriptor(id: "school", title: "학교"),
                try CalendarImportTestSupport.descriptor(id: "home", title: "집"),
            ],
            events: CopyFixture.events
        )
        let source = FirstRunDataSource.live(store: store, eventAccess: access, calendar: CopyFixture.calendar)
        var director = FirstRunConversationDirector(knownFacts: try await source.loadKnownFacts())

        // The calendar path, through the usual week.
        _ = try director.send(.chooseExperience(.unsure))
        _ = try director.send(.continueFromReflection)
        _ = try director.send(.acceptPromise)
        _ = try director.send(.chooseAcquisition(.calendar))
        #expect(try director.send(.calendarPermissionResolved(.fullAccess)).effects == [.loadCalendars])
        let calendars = try await source.loadCalendars()
        _ = try director.send(.calendarsLoaded(calendars))
        _ = try director.send(.confirmCalendarSources(["school", "home"]))
        let week = PlanningWeek(calendar: CopyFixture.calendar).interval(containing: CopyFixture.now)
        _ = try director.send(.chooseRepresentativeWeek(week))
        #expect(try director.send(.confirmRepresentativeWeek(true)).effects
                == [.loadCalendarEvents(calendarIDs: ["home", "school"], week: week)])
        let weekEvents = try await source.loadEvents(["home", "school"], week)
        _ = try director.send(.calendarEventsLoaded(weekEvents))

        // The lab of this week's Tuesday is ticked, and its weekly repeat becomes a 보호 일정.
        let lab = try #require(director.state.draft.calendarEvents.first {
            $0.title == "연구실" && $0.start == CopyFixture.at(2026, 12, 1, 14)
        })
        _ = try director.send(.chooseCalendarEvents([lab.id]))
        let pattern = try #require(FirstRunCalendarPatternDraftBuilder.make(event: lab, calendar: CopyFixture.calendar))
        _ = try director.send(.confirmCurrentCalendarEvent(pattern))
        _ = try director.send(.confirmSleep([try CopyFixture.sleep]))
        _ = try director.send(.chooseAddFixedCommitment(false))
        _ = try director.send(.chooseAddDailyPattern(false))
        let reality = try director.send(.confirmReality)
        guard case .confirmReality(let patterns)? = reality.effects.first else {
            Issue.record("The usual week is saved before the life structure")
            return
        }
        let realityFacts = try await source.confirmReality(patterns, CopyFixture.now)
        _ = try director.send(.realityCommitted(realityFacts))

        // A 카테고리 for each calendar, saved with the life structure; the copy step follows.
        _ = try director.send(.setAreas([
            FirstRunAreaDraft(id: "study", name: "학업", symbolName: nil),
            FirstRunAreaDraft(id: "life", name: "생활", symbolName: nil),
        ]))
        _ = try director.send(.setProject(nil))
        _ = try director.send(.setRoutine(nil))
        let structure = director.state.draft.lifeStructure
        #expect(try director.send(.confirmLifeStructure).effects == [.confirmLifeStructure(structure)])
        let (receipt, facts) = try await source.confirmLifeStructure(structure, CopyFixture.now)
        let committed = try director.send(.lifeStructureCommitted(receipt, facts))
        #expect(committed.state.chapter == .calendarCopy)
        #expect(committed.effects == [.saveCheckpoint(.lifeStructureConfirmed)])
        let study = try #require(receipt.areaIDsByDraftID["study"])
        let life = try #require(receipt.areaIDsByDraftID["life"])

        // The step offers First Run's calendars, both chosen, as FirstRunView makes it.
        let model = CalendarCopyImportViewModel(
            eventAccess: access,
            store: store,
            calendar: CopyFixture.calendar,
            now: { CopyFixture.now },
            calendarIdentifiers: director.state.draft.selectedCalendarIDs
        )
        await model.start()
        #expect(model.phase == .choosing)
        #expect(Set(model.calendars.map(\.calendarIdentifier)) == ["school", "home"])
        #expect(model.selectedCalendarIdentifiers == ["school", "home"])
        #expect(!model.canContinue, "Each calendar needs a 카테고리")
        model.setCategory(study, for: "school")
        model.setCategory(life, for: "home")
        #expect(model.canContinue)

        await model.readSummary()
        let summary = try #require(model.summary)
        #expect(summary == CalendarCopyImportSummary(
            scheduleEntries: 4,
            memos: 1,
            skipped: CalendarCopySkips(madeIntoProtectedTime: 3),
            unreadable: 0
        ))
        #expect(summary.skipRows == [.init(label: "보호 일정으로 만든 일정", count: 3)])
        await model.importSummarized()
        #expect(model.phase == .finished(.copied(scheduleEntries: 4, memos: 1)))

        // The lab is in Marune only as its 보호 일정; the rest is in its calendar's 카테고리.
        let context = ModelContext(persistence.container)
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        #expect(!blocks.contains { $0.title == "연구실" })
        let entries = try context.fetch(FetchDescriptor<WorkItem>()).filter(\.isScheduleEntry)
        #expect(entries.map(\.title).sorted() == ["가족 저녁", "영어 스터디", "영어 스터디", "팀 회의"])
        for entry in entries {
            #expect(entry.standaloneLifeArea?.id == (entry.title == "가족 저녁" ? life : study), "\(entry.title)")
        }
        let memos = blocks.filter { $0.kind == .maruneFixed && $0.timeSemantics == .allDay }
        #expect(memos.map(\.title) == ["제주 여행"])
        #expect(memos.first?.lifeArea?.id == life)
        #expect(try context.fetchCount(FetchDescriptor<ImportOrigin>()) == 5)
        let protectedTime = try await store.fetchRecurringTimePatterns()
        #expect(protectedTime.contains {
            $0.label == "연구실" && $0.provenance == RecurringTimePatternProvenance(
                providerRaw: "eventKit", calendarIdentifier: "school", eventIdentifier: "item-lab"
            )
        })

        #expect(try director.send(.finishCalendarCopy).state.chapter == .ready)
    }

    @Test("On the calendar path the copy follows the life structure, and 나중에 할게요 or 다음 leads on to Ready")
    func copyStepFollowsTheLifeStructure() throws {
        var facts = FirstRunKnownFacts.empty
        facts.areas = [FirstRunExistingArea(id: UUID(), name: "학업")]
        let receipt = FirstRunLifeStructureReceipt(
            areaIDsByDraftID: [:], projectIDsByDraftID: [:], routineIDsByDraftID: [:],
            insertedAreas: 1, insertedProjects: 0, insertedRoutines: 0
        )
        var committed = FirstRunConversationDirector(state: state(
            .lifeStructureReview,
            path: .calendar,
            calendars: ["school"],
            knownFacts: .empty,
            structure: FirstRunLifeStructureDraft(areas: [
                FirstRunAreaDraft(id: "study", name: "학업", symbolName: nil),
            ])
        ))
        let afterCommit = try committed.send(.lifeStructureCommitted(receipt, facts))
        #expect(afterCommit.state.chapter == .calendarCopy)
        #expect(afterCommit.effects == [.saveCheckpoint(.lifeStructureConfirmed)])

        // Nothing new to save, with a 카테고리 stored before.
        var unchanged = FirstRunConversationDirector(state: state(
            .lifeStructureReview, path: .calendar, calendars: ["school"], knownFacts: facts
        ))
        let confirmed = try unchanged.send(.confirmLifeStructure)
        #expect(confirmed.state.chapter == .calendarCopy)
        #expect(confirmed.effects == [.saveCheckpoint(.lifeStructureConfirmed)])

        // The step ends the same way whether it copied or was skipped, and saves nothing itself.
        let finished = try unchanged.send(.finishCalendarCopy)
        #expect(finished.state.chapter == .ready)
        #expect(finished.effects.isEmpty)
        #expect(try unchanged.send(.complete).effects == [.complete])
    }

    @Test("The manual path, no chosen calendar, or no 카테고리 goes from the life structure to Ready")
    func readyWithoutCalendarsOrCategories() throws {
        var facts = FirstRunKnownFacts.empty
        facts.areas = [FirstRunExistingArea(id: UUID(), name: "학업")]
        let cases: [(FirstRunAcquisitionPath, Set<String>, FirstRunKnownFacts)] = [
            (.manual, [], facts),
            (.calendar, [], facts),
            (.calendar, ["school"], .empty),
        ]
        for (path, calendars, known) in cases {
            var director = FirstRunConversationDirector(state: state(
                .lifeStructureReview, path: path, calendars: calendars, knownFacts: known
            ))
            #expect(try director.send(.confirmLifeStructure).state.chapter == .ready, "\(path) \(calendars)")
        }
        var ready = FirstRunConversationDirector(state: state(
            .ready, path: .calendar, calendars: ["school"], knownFacts: facts
        ))
        #expect(throws: FirstRunDirectorError.self) {
            _ = try ready.send(.finishCalendarCopy)
        }
    }

    @Test("A calendar path's usual week with nothing new confirms without a write: no calendar choice is saved")
    func calendarPathWithoutPatternsWritesNothing() throws {
        var director = FirstRunConversationDirector(state: state(
            .realityReview, path: .calendar, calendars: ["school"], knownFacts: .empty
        ))
        let output = try director.send(.confirmReality)
        #expect(output.effects == [.saveCheckpoint(.realityConfirmed)])
        #expect(output.state.chapter == .lifeArea)
    }

    private func state(
        _ chapter: FirstRunChapter,
        path: FirstRunAcquisitionPath,
        calendars: Set<String>,
        knownFacts: FirstRunKnownFacts,
        structure: FirstRunLifeStructureDraft = FirstRunLifeStructureDraft()
    ) -> FirstRunConversationState {
        var draft = FirstRunDraft(acquisitionPath: path)
        draft.selectedCalendarIDs = calendars
        draft.lifeStructure = structure
        return FirstRunConversationState(
            chapter: chapter,
            knownFacts: knownFacts,
            draft: draft,
            checkpoint: .realityConfirmed,
            failureCode: nil
        )
    }
}
