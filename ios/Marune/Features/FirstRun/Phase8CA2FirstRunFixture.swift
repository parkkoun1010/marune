#if DEBUG
import Foundation
import SwiftData
import SwiftUI

enum Phase8CA2FirstRunFixture {
    @MainActor
    static func makeView(forceFreshJourney: Bool = false) -> some View {
        let arguments = ProcessInfo.processInfo.arguments
        let screen = arguments.firstValue(after: "-phase8ca2Screen") ?? "introduction"
        let freshJourney = forceFreshJourney
            || screen == "introduction"
            || arguments.contains("-phase8ca2FreshJourney")
        if arguments.contains("-phase8ca2StoredJourney") || screen == "now" {
            let requestedID = arguments.firstValue(after: "-phase8ca2QAStoreID")
            return makeStoredJourneyView(
                sessionID: requestedID,
                completedInitially: screen == "now"
            )
        }
        let fixtureFacts = freshJourney ? .empty : knownFacts
        // A device that stopped after its life structure opens where the director resumes it.
        let state = screen == "resumeAfterLifeStructure"
            ? FirstRunConversationDirector(knownFacts: fixtureFacts, checkpoint: .lifeStructureConfirmed).state
            : makeState(
                screen: screen,
                nonRecurringEvent: arguments.contains("-phase8ca2NonRecurringEvent"),
                freshJourney: freshJourney,
                knownFacts: fixtureFacts
            )
        let suite = UserDefaults(suiteName: "Phase8CA2FirstRunFixture")!
        suite.removePersistentDomain(forName: "Phase8CA2FirstRunFixture")
        let coordinator = FirstRunCoordinator(
            state: state,
            dataSource: fixtureDataSource(
                calendarDenied: arguments.contains("-phase8ca2CalendarDenied"),
                knownFacts: fixtureFacts
            ),
            progress: FirstRunProgressStore(defaults: suite),
            now: { fixedNow }
        )
        return AnyView(Phase8CA2FirstRunFixtureHost(
            coordinator: coordinator,
            calendar: calendar,
            referenceNow: fixedNow,
            presentationSeed: presentationSeed(for: screen),
            calendarCopy: calendarCopyModel
        ))
    }

    @MainActor
    static func makeControlledPersistentView(sessionID: String) -> some View {
        makeStoredJourneyView(sessionID: sessionID, completedInitially: false)
    }

    @MainActor
    private static func makeStoredJourneyView(
        sessionID: String?,
        completedInitially: Bool
    ) -> AnyView {
        let resolvedID = sessionID.flatMap { UUID(uuidString: $0) != nil ? $0 : nil }
            ?? UUID().uuidString.lowercased()
        let persistenceResult = Result<PersistenceController, Error> {
            if sessionID == nil && !completedInitially {
                return try PersistenceController.preview()
            }
            let support = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            let url = try Phase8CValidationEnvironment.firstRunQAStoreURL(
                applicationSupportRoot: support,
                sessionID: resolvedID
            )
            return try PersistenceController.temporaryDisk(at: url)
        }
        let suiteName = Phase8CValidationEnvironment.firstRunQAProgressSuiteName(
            sessionID: resolvedID
        )
        let progressDefaults = UserDefaults(suiteName: suiteName)!
        if sessionID == nil {
            progressDefaults.removePersistentDomain(forName: suiteName)
        }
        let progress = FirstRunProgressStore(defaults: progressDefaults)
        if completedInitially {
            progress.save(.completed)
        }
        return AnyView(Phase8CA2StoredJourneyHost(
            persistenceResult: persistenceResult,
            progress: progress,
            calendar: calendar,
            referenceNow: fixedNow
        ))
    }

    static let fixedNow = date(2026, 8, 26, 9)

    static var calendar: Calendar {
        var value = Calendar(identifier: .gregorian)
        value.locale = Locale(identifier: "ko_KR")
        value.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return value
    }

    @MainActor
    private static func fixtureDataSource(
        calendarDenied: Bool,
        knownFacts: FirstRunKnownFacts
    ) -> FirstRunDataSource {
        FirstRunDataSource(
            loadKnownFacts: { knownFacts },
            requestCalendarAccess: { calendarDenied ? .denied : .fullAccess },
            loadCalendars: {
                FirstRunCalendarSourceLoad(
                    calendars: calendars,
                    selectedCalendarIDs: []
                )
            },
            loadEvents: { _, _ in events },
            confirmReality: { _, _ in knownFacts },
            confirmLifeStructure: { draft, _ in
                let receipt = FirstRunLifeStructureReceipt(
                    areaIDsByDraftID: Dictionary(uniqueKeysWithValues: draft.areas.map { ($0.id, stableUUID($0.id)) }),
                    projectIDsByDraftID: Dictionary(uniqueKeysWithValues: draft.projects.map { ($0.id, stableUUID($0.id)) }),
                    routineIDsByDraftID: Dictionary(uniqueKeysWithValues: draft.routines.map { ($0.id, stableUUID($0.id)) }),
                    insertedAreas: draft.areas.count,
                    insertedProjects: draft.projects.count,
                    insertedRoutines: draft.routines.count
                )
                return (receipt, knownFacts)
            }
        )
    }

    private static func makeState(
        screen: String,
        nonRecurringEvent: Bool,
        freshJourney: Bool,
        knownFacts: FirstRunKnownFacts
    ) -> FirstRunConversationState {
        let chapter = chapter(for: screen)
        var draft = FirstRunDraft()
        if !freshJourney {
            draft.calendars = calendars
            draft.selectedCalendarIDs = ["study", "life"]
            draft.representativeWeek = DateInterval(
                start: date(2026, 8, 24),
                end: date(2026, 8, 31)
            )
            let fixtureEvents = nonRecurringEvent ? [oneTimeEvent] : events
            draft.calendarEvents = fixtureEvents
            draft.selectedCalendarEventIDs = [fixtureEvents[0].id]
        }
        draft.patternWrites = freshJourney ? [] : patterns(for: screen)
        draft.lifeStructure = freshJourney ? FirstRunLifeStructureDraft() : lifeStructure
        if chapter == .dailyPatternEditor {
            draft.dailyPatternShape = .flexible
        }
        return FirstRunConversationState(
            chapter: chapter,
            knownFacts: knownFacts,
            draft: draft,
            checkpoint: chapter == .ready ? .lifeStructureConfirmed : .notStarted,
            failureCode: nil
        )
    }

    private static func chapter(for screen: String) -> FirstRunChapter {
        switch screen {
        case "sleepEvery", "sleepWeekdayWeekend", "sleepCustom", "smallPhone": .sleepEditor
        case "weeklyAfterSleep", "weeklyAfterTravel": .fixedCommitmentPrompt
        case "fixedTravelEditor", "fixedDraftLeakEditor": .fixedCommitmentEditor
        case "dailyLifeEditor": .dailyPatternEditor
        case "weeklyAfterDinner", "overlapWarning": .dailyPatternPrompt
        case "lifeMapGrowing": .routine
        default: FirstRunChapter(rawValue: screen) ?? .introduction
        }
    }

    private static func presentationSeed(for screen: String) -> FirstRunPresentationSeed {
        var seed = FirstRunPresentationSeed()
        switch screen {
        case "sleepWeekdayWeekend":
            seed.sleepDraft.selectMode(.weekdayWeekend)
            seed.sleepDraft.rows[0].startMinute = 60
            seed.sleepDraft.rows[0].endMinute = 480
            seed.sleepDraft.rows[1].startMinute = 120
            seed.sleepDraft.rows[1].endMinute = 600
        case "sleepCustom", "smallPhone":
            seed.sleepDraft = .custom(rows: [
                .init(id: "mtth", weekdays: [2, 3, 5], startMinute: 60, endMinute: 480),
                .init(id: "wf", weekdays: [4, 6], startMinute: 120, endMinute: 540),
                .init(id: "weekend", weekdays: [1, 7], startMinute: 180, endMinute: 660),
            ], requiresCompleteWeek: true)
            // The sleep editor's rows are a sleep's days, so 평일/주말 there groups sleep's nights.
            seed.sleepDraft.holdsSleepDays = true
        case "fixedTravelEditor", "fixedDraftLeakEditor":
            var value = FirstRunFixedCommitmentEditorDraft.clean()
            value.label = screen == "fixedDraftLeakEditor" ? "테스트 수업" : "수업"
            value.dayPattern = screen == "fixedTravelEditor"
                ? .custom(rows: [
                    .init(
                        id: "tuesday", weekdays: [3], startMinute: 600, endMinute: 720,
                        travelBeforeMinutes: 40, travelAfterMinutes: 0
                    ),
                    .init(
                        id: "thursday", weekdays: [5], startMinute: 540, endMinute: 600,
                        travelBeforeMinutes: 0, travelAfterMinutes: 40
                    ),
                ])
                : .custom(rows: [
                    .init(
                        id: "mw", weekdays: [2, 4], startMinute: 840, endMinute: 1_020,
                        travelBeforeMinutes: 40, travelAfterMinutes: 40
                    ),
                ])
            seed.fixedDraft = value
            if screen == "fixedTravelEditor" {
                seed.activePeriodEnabled = true
            }
        case "dailyLifeEditor":
            var value = FirstRunDailyLifeEditorDraft.clean()
            value.label = "저녁"
            value.dayPattern.rows[0].startMinute = 1_110
            value.dayPattern.rows[0].endMinute = 1_200
            value.dayPattern.rows[0].requiredMinutes = 60
            seed.dailyDraft = value
        case "lifeArea":
            seed.selectedAreas = ["일·커리어", "건강"]
        case "project":
            seed.projectTitle = "취업 포트폴리오 완성하기"
            seed.projectAreaSelection = "draft:school"
        case "routine", "lifeMapGrowing":
            seed.routineTitle = "운동"
            seed.routineDesired = 4
            seed.routineHasMinimum = true
            seed.routineMinimum = 3
            seed.routineAreaSelection = "draft:health"
        default:
            break
        }
        return seed
    }

    private static var calendars: [CalendarDescriptor] {
        [
            try! CalendarDescriptor(
                calendarIdentifier: "study", title: "학교", sourceIdentifier: "icloud",
                sourceTitle: "iCloud", sourceTypeRaw: "calDAV", calendarTypeRaw: "calDAV",
                allowsContentModifications: true, isImmutable: false,
                isSubscribed: false, isBirthdayCalendar: false
            ),
            try! CalendarDescriptor(
                calendarIdentifier: "life", title: "생활", sourceIdentifier: "local",
                sourceTitle: "iPhone", sourceTypeRaw: "local", calendarTypeRaw: "local",
                allowsContentModifications: true, isImmutable: false,
                isSubscribed: false, isBirthdayCalendar: false
            ),
        ]
    }

    private static var events: [FirstRunCalendarEvent] {
        [FirstRunCalendarEvent(
            id: "class-weekly", title: "학교 / 수업",
            start: date(2026, 8, 26, 9), end: date(2026, 8, 26, 12),
            isAllDay: false, recurrence: .weekly(try! RecurringWeekdaySet(bitmask: 0b0001000)),
            provenance: RecurringTimePatternProvenance(
                providerRaw: "fixture", calendarIdentifier: "study", eventIdentifier: "class"
            )
        )]
    }

    /// The copy step over an in-memory store with the fixture's 카테고리 and the 보호 일정 made from
    /// the class series, and EventKit as a fake: the summary leaves the series out.
    @MainActor
    private static func calendarCopyModel(_ calendarIDs: Set<String>) -> CalendarCopyImportViewModel {
        let persistence = try! PersistenceController.preview()
        let context = persistence.container.mainContext
        for (index, name) in ["학교", "건강", "개인"].enumerated() {
            context.insert(LifeArea(name: name, sortOrder: index, createdAt: fixedNow))
        }
        context.insert(RecurringTimePattern(try! RecurringTimePatternValue(
            label: "학교 / 수업",
            kind: .fixedCommitment,
            weekdays: RecurringWeekdaySet(bitmask: 0b0001000),
            timeShape: .fixed(startMinute: 9 * 60, durationMinutes: 180),
            treatment: .unavailable,
            origin: .calendarConfirmed,
            provenance: RecurringTimePatternProvenance(
                providerRaw: "eventKit", calendarIdentifier: "study", eventIdentifier: "class"
            ),
            createdAt: fixedNow
        )))
        try! context.save()
        return CalendarCopyImportViewModel(
            eventAccess: Phase8CA2CopyCalendarAccess(calendars: calendars, events: copyEvents),
            store: persistence.planningOwner,
            calendar: calendar,
            now: { fixedNow },
            calendarIdentifiers: calendarIDs
        )
    }

    /// What EventKit holds for the copy step: three classes of the series, an exam, a club meeting,
    /// and a family trip all day.
    private static var copyEvents: [EventKitRawEvent] {
        let classes = [date(2026, 8, 26, 9), date(2026, 9, 2, 9), date(2026, 9, 9, 9)].map {
            copyEvent("학교 / 수업", calendar: "study", item: "class", from: $0, to: $0.addingTimeInterval(3 * 3_600), repeats: true)
        }
        return classes + [
            copyEvent("중간고사", calendar: "study", item: "exam", from: date(2026, 9, 1, 10), to: date(2026, 9, 1, 12)),
            copyEvent("동아리 모임", calendar: "life", item: "club", from: date(2026, 8, 28, 19), to: date(2026, 8, 28, 21)),
            // All day on the 5th and 6th, ending as EventKit ends one, a second before the next day.
            copyEvent("가족 여행", calendar: "life", item: "trip", from: date(2026, 9, 5), to: date(2026, 9, 7).addingTimeInterval(-1), allDay: true),
        ]
    }

    private static func copyEvent(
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
            calendarTitle: calendar == "study" ? "학교" : "생활",
            sourceIdentifier: calendar == "study" ? "icloud" : "local",
            sourceTitle: calendar == "study" ? "iCloud" : "iPhone",
            sourceTypeRaw: calendar == "study" ? "calDAV" : "local",
            calendarTypeRaw: calendar == "study" ? "calDAV" : "local",
            calendarItemIdentifier: item,
            externalIdentifier: "ext-\(item)",
            occurrenceDate: start,
            title: title,
            notes: nil,
            location: nil,
            urlString: nil,
            start: start,
            end: end,
            timeZoneIdentifier: allDay ? nil : "Asia/Seoul",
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

    private static var oneTimeEvent: FirstRunCalendarEvent {
        FirstRunCalendarEvent(
            id: "one-time-class",
            title: "특강",
            start: date(2026, 8, 26, 9),
            end: date(2026, 8, 26, 11),
            isAllDay: false,
            recurrence: .none,
            provenance: RecurringTimePatternProvenance(
                providerRaw: "fixture",
                calendarIdentifier: "study",
                eventIdentifier: "one-time-class"
            )
        )
    }

    private static func patterns(for screen: String) -> [RecurringTimePatternWriteValues] {
        if screen == "overlapWarning" { return overlapWarningPatterns }
        var values = [sleepPattern]
        switch screen {
        case "weeklyAfterTravel", "dailyLifeEditor", "weeklyAfterDinner", "realityReview":
            values.append(fixedPattern)
        default:
            break
        }
        if ["weeklyAfterDinner", "realityReview"].contains(screen) {
            values.append(dinnerPattern)
        }
        return values
    }

    private static var overlapWarningPatterns: [RecurringTimePatternWriteValues] {
        [
            sleepPattern,
            RecurringTimePatternWriteValues(
                label: "사용자 인지 공학", kind: .fixedCommitment,
                weekdays: try! RecurringWeekdaySet(bitmask: 1 << 2),
                timeShape: .fixed(startMinute: 10 * 60, durationMinutes: 120),
                treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
                travelBeforeMinutes: 60, travelAfterMinutes: 60,
                origin: .manual, provenance: nil
            ),
            RecurringTimePatternWriteValues(
                label: "사용자 인지 공학", kind: .fixedCommitment,
                weekdays: try! RecurringWeekdaySet(bitmask: 1 << 4),
                timeShape: .fixed(startMinute: 9 * 60, durationMinutes: 60),
                treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
                travelBeforeMinutes: 60, travelAfterMinutes: 60,
                origin: .manual, provenance: nil
            ),
            fixedMeal(label: "아침", startMinute: 8 * 60, durationMinutes: 30),
            fixedMeal(label: "점심", startMinute: 12 * 60, durationMinutes: 60),
            fixedMeal(label: "저녁", startMinute: 20 * 60, durationMinutes: 30),
        ]
    }

    private static func fixedMeal(
        label: String,
        startMinute: Int,
        durationMinutes: Int
    ) -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: label, kind: .meal,
            weekdays: try! RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .fixed(
                startMinute: startMinute,
                durationMinutes: durationMinutes
            ),
            treatment: .protected, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0,
            origin: .manual, provenance: nil
        )
    }

    private static var sleepPattern: RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: "수면", kind: .sleep, weekdays: try! RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
        )
    }

    private static var fixedPattern: RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: "수업", kind: .fixedCommitment,
            weekdays: try! RecurringWeekdaySet(bitmask: (1 << 1) | (1 << 3)),
            timeShape: .fixed(startMinute: 14 * 60, durationMinutes: 180),
            treatment: .unavailable, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 40, travelAfterMinutes: 40, origin: .manual, provenance: nil
        )
    }

    private static var dinnerPattern: RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: "저녁", kind: .meal, weekdays: try! RecurringWeekdaySet(bitmask: 0x7f),
            timeShape: .flexibleProtected(
                windowStartMinute: 18 * 60 + 30,
                windowLengthMinutes: 90,
                requiredProtectedMinutes: 60
            ),
            treatment: .protected, activeStartDateKey: nil, activeEndDateKey: nil,
            travelBeforeMinutes: 0, travelAfterMinutes: 0, origin: .manual, provenance: nil
        )
    }

    private static var lifeStructure: FirstRunLifeStructureDraft {
        FirstRunLifeStructureDraft(
            areas: [
                FirstRunAreaDraft(id: "school", name: "학교", symbolName: "book"),
                FirstRunAreaDraft(id: "health", name: "건강", symbolName: "heart")
            ],
            projects: [FirstRunProjectDraft(
                id: "portfolio", title: "포트폴리오 완성", areaDraftID: "school", existingAreaID: nil
            )],
            routines: [FirstRunRoutineDraft(
                id: "exercise", title: "운동", target: .band(minimum: 2, desired: 3),
                areaDraftID: "health", existingAreaID: nil
            )]
        )
    }

    private static var knownFacts: FirstRunKnownFacts {
        FirstRunKnownFacts(
            recurringPatterns: [],
            areas: [FirstRunExistingArea(id: stableUUID("personal"), name: "개인")],
            projects: [],
            routines: [],
            hasScheduleReality: false, hasExecutionReality: false
        )
    }

    private static func stableUUID(_ value: String) -> UUID {
        let sum = value.utf8.reduce(UInt64(0)) { ($0 &* 1099511628211) ^ UInt64($1) }
        return UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llx", sum & 0xffffffffffff))!
    }

    private static func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }
}

private extension Array where Element == String {
    func firstValue(after key: String) -> String? {
        guard let index = firstIndex(of: key), indices.contains(index + 1) else { return nil }
        return self[index + 1]
    }
}

@MainActor
private struct Phase8CA2FirstRunFixtureHost: View {
    @State private var coordinator: FirstRunCoordinator
    let calendar: Calendar
    let referenceNow: Date
    let presentationSeed: FirstRunPresentationSeed
    let calendarCopy: @MainActor (Set<String>) -> CalendarCopyImportViewModel

    init(
        coordinator: FirstRunCoordinator,
        calendar: Calendar,
        referenceNow: Date,
        presentationSeed: FirstRunPresentationSeed,
        calendarCopy: @escaping @MainActor (Set<String>) -> CalendarCopyImportViewModel
    ) {
        _coordinator = State(initialValue: coordinator)
        self.calendar = calendar
        self.referenceNow = referenceNow
        self.presentationSeed = presentationSeed
        self.calendarCopy = calendarCopy
    }

    var body: some View {
        Group {
            if coordinator.didComplete {
                ContentUnavailableView(
                    "First Run QA가 끝났어요",
                    systemImage: "checkmark.seal",
                    description: Text("저장형 QA 여정에서 Now · Plan · Reflect 연속성을 확인해 주세요.")
                )
                .accessibilityIdentifier("phase8ca2.fixture.completed")
            } else {
                FirstRunView(
                    coordinator: coordinator,
                    calendar: calendar,
                    referenceNow: referenceNow,
                    presentationSeed: presentationSeed,
                    calendarCopy: calendarCopy
                )
            }
        }
    }
}

@MainActor
private struct Phase8CA2StoredJourneyHost: View {
    let persistenceResult: Result<PersistenceController, Error>
    let progress: FirstRunProgressStore
    let calendar: Calendar
    let referenceNow: Date

    var body: some View {
        switch persistenceResult {
        case .success(let persistence):
            let store = persistence.planningOwner
            let context = persistence.container.mainContext
            let planning = PlanningCommandDataSource(store: store, calendar: calendar)
            let firstRun = FirstRunDataSource.live(
                store: store,
                eventAccess: Phase8CA2EmptyCalendarAccess(),
                calendar: calendar
            )
            let core = MaruneCoreExperienceView(
                executionDataSource: nil,
                calendarDataSource: ScheduleCalendarDataSource(scheduleStore: store),
                proposalDataSource: nil,
                reviewDataSource: planning.review,
                calendar: calendar,
                now: { referenceNow },
                refreshesOnForeground: false,
                planRealityContent: AnyView(Phase8CA2PostCompletionRealityView(
                    store: store,
                    calendar: calendar
                )),
                planningContent: { onApplied, _ in
                    AnyView(PlanningCommandView(
                        dataSource: planning,
                        calendar: calendar,
                        onApplied: onApplied
                    ))
                },
                managementContent: { _ in
                    AnyView(Phase8CA2PostCompletionManagementView(
                        context: context,
                        persistence: persistence,
                        store: store
                    ))
                }
            )
            FirstRunGateView(
                dataSource: firstRun,
                progress: progress,
                calendar: calendar,
                content: AnyView(core),
                calendarCopy: { calendarIDs in
                    CalendarCopyImportViewModel(
                        eventAccess: Phase8CA2EmptyCalendarAccess(),
                        store: store,
                        calendar: calendar,
                        now: { referenceNow },
                        calendarIdentifiers: calendarIDs
                    )
                },
                now: { referenceNow }
            )
            .modelContainer(persistence.container)
        case .failure:
            ContentUnavailableView(
                "격리된 QA 저장소를 열지 못했어요",
                systemImage: "externaldrive.badge.exclamationmark"
            )
        }
    }
}

private struct Phase8CA2EmptyCalendarAccess: CalendarEventAccessing {
    func authorizationStatus() async -> CalendarEventAuthorizationStatus { .denied }
    func requestFullAccess() async throws -> CalendarEventAuthorizationStatus { .denied }
    func fetchCalendars() async throws -> [CalendarDescriptor] { [] }
    func fetchEvents(in request: CalendarEventFetchRequest) async throws -> CalendarEventFetchResult {
        CalendarEventFetchResult(events: [], unreadable: 0)
    }
}

/// EventKit for the copy step: the fixture's calendars, and the events of the calendars asked for.
private struct Phase8CA2CopyCalendarAccess: CalendarEventAccessing {
    let calendars: [CalendarDescriptor]
    let events: [EventKitRawEvent]

    func authorizationStatus() async -> CalendarEventAuthorizationStatus { .fullAccess }
    func requestFullAccess() async throws -> CalendarEventAuthorizationStatus { .fullAccess }
    func fetchCalendars() async throws -> [CalendarDescriptor] { calendars }
    func fetchEvents(in request: CalendarEventFetchRequest) async throws -> CalendarEventFetchResult {
        let asked = Set(request.calendarIdentifiers)
        return CalendarEventFetchResult(
            events: events.filter { asked.contains($0.calendarIdentifier) },
            unreadable: 0
        )
    }
}

@MainActor
private struct Phase8CA2PostCompletionRealityView: View {
    let store: ScheduleStoreActor
    let calendar: Calendar

    @State private var model = FirstRunWeeklyFrameModel(
        patterns: [],
        calendarEvents: []
    )
    @State private var didLoad = false

    var body: some View {
        Group {
            if didLoad {
                FirstRunWeeklyFrame(
                    model: model,
                    expanded: false,
                    title: "보호 일정"
                )
            } else {
                MaruneSurface {
                    ProgressView("보호 일정을 불러오는 중…")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("phase8ca2.postCompletion.reality")
        .task {
            guard !didLoad else { return }
            let facts = try? await store.firstRunKnownFacts()
            model = FirstRunWeeklyFrameModel(
                patterns: facts?.recurringPatterns.map(Self.writeValues) ?? [],
                calendarEvents: [],
                calendar: calendar
            )
            didLoad = true
        }
    }

    private static func writeValues(
        _ value: RecurringTimePatternValue
    ) -> RecurringTimePatternWriteValues {
        RecurringTimePatternWriteValues(
            label: value.label,
            kind: value.kind,
            weekdays: value.weekdays,
            timeShape: value.timeShape,
            treatment: value.treatment,
            activeStartDateKey: value.activeStartDateKey,
            activeEndDateKey: value.activeEndDateKey,
            travelBeforeMinutes: value.travelBeforeMinutes,
            travelAfterMinutes: value.travelAfterMinutes,
            origin: value.origin,
            provenance: value.provenance
        )
    }
}

@MainActor
private struct Phase8CA2PostCompletionManagementView: View {
    let context: ModelContext
    let persistence: PersistenceController
    let store: ScheduleStoreActor

    var body: some View {
        List {
            Section("내 삶") {
                NavigationLink {
                    Phase8CA2PostCompletionLifeStructureView(store: store)
                } label: {
                    Label("카테고리", systemImage: "square.grid.2x2")
                }
                .accessibilityIdentifier("management.lifeStructure")

                NavigationLink {
                    ProjectListView(
                        context: context,
                        planningOwner: persistence.planningOwner
                    )
                } label: {
                    Label("프로젝트", systemImage: "target")
                }
                .accessibilityIdentifier("management.projects")

                NavigationLink {
                    RoutineListView(
                        context: context,
                        planningOwner: persistence.planningOwner
                    )
                } label: {
                    Label("루틴", systemImage: "arrow.triangle.2.circlepath")
                }
                .accessibilityIdentifier("management.routines")
            }

            Section("QA 안전 경계") {
                Label("이 세션의 격리 저장소만 사용", systemImage: "checkmark.shield")
                Label("Apple 캘린더 접근 없음", systemImage: "calendar.badge.exclamationmark")
            }
        }
        .navigationTitle("관리")
        .accessibilityIdentifier("phase8ca2.postCompletion.management")
    }
}

@MainActor
private struct Phase8CA2PostCompletionLifeStructureView: View {
    let store: ScheduleStoreActor

    @State private var knownFacts = FirstRunKnownFacts.empty
    @State private var didLoad = false

    var body: some View {
        ScrollView {
            Group {
                if didLoad {
                    FirstRunLifeStructureView(
                        model: FirstRunLifeMapModel(
                            knownFacts: knownFacts,
                            draft: FirstRunLifeStructureDraft()
                        ),
                        expanded: true
                    )
                } else {
                    MaruneSurface {
                        ProgressView("내 삶을 불러오는 중…")
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            .padding(20)
        }
        .background(MaruneVisualFoundation.background.ignoresSafeArea())
        .navigationTitle("내 삶")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("phase8ca2.postCompletion.lifeStructure")
        .task {
            guard !didLoad else { return }
            knownFacts = (try? await store.firstRunKnownFacts()) ?? .empty
            didLoad = true
        }
    }
}
#endif
