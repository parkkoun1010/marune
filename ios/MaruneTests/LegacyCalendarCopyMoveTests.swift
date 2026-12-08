import Foundation
import SwiftData
import Testing
@testable import Marune

/// 2026-12-01, slice 5 of the Apple copy-once plan (`docs/APPLE_COPY_ONCE_PLAN.md`): earlier imports
/// move. The blocks an import made before the copy become 일정 and 메모 in place, keep where they came
/// from as the copy keeps it, and lose their links, in one save.
private enum MoveFixture {
    static let seoul = TimeZone(identifier: "Asia/Seoul")!
    /// When the earlier import ran.
    static let imported = at(1, 8)
    static let now = at(2, 9)
    static let hash = String(repeating: "a", count: 64)

    static let work = "calendar:fp-work"
    static let family = "calendar:fp-family"
    static let unknown = ""

    /// `hour:minute:second` on `day` December 2026, in Seoul.
    static func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoul
        return calendar.date(from: DateComponents(
            year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second
        ))!
    }

    static func key(_ identifier: String, _ occurrenceDateKey: String? = nil) -> String {
        OutsideCalendarEvent.originKey(
            source: "eventKit",
            identifier: identifier,
            occurrenceDateKey: occurrenceDateKey
        )
    }

    /// An event as EventKit hands it to the copy.
    static func event(
        _ title: String,
        calendar: String,
        item: String,
        external: String,
        from start: Date,
        to end: Date,
        timeZone: String? = nil,
        allDay: Bool = false,
        occurrence: Date? = nil,
        repeats: Bool = false,
        detached: Bool = false
    ) -> EventKitRawEvent {
        EventKitRawEvent(
            calendarIdentifier: calendar,
            calendarTitle: calendar,
            sourceIdentifier: "source",
            sourceTitle: "iCloud",
            sourceTypeRaw: "calDAV",
            calendarTypeRaw: "calDAV",
            calendarItemIdentifier: item,
            externalIdentifier: external,
            occurrenceDate: occurrence ?? start,
            title: title,
            notes: nil,
            location: nil,
            urlString: nil,
            start: start,
            end: end,
            timeZoneIdentifier: timeZone,
            isAllDay: allDay,
            availabilityRaw: "busy",
            statusRaw: "confirmed",
            isDetached: detached,
            lastModifiedDate: nil,
            recurrenceRules: repeats
                ? [EventKitRecurrenceRuleValue(frequency: .weekly, interval: 1, firstDayOfTheWeek: 0)]
                : []
        )
    }

    /// The events behind the earlier imports that had an identifier, as an import reads them today.
    /// The cancelled meeting has been confirmed again since.
    static var sameEvents: [EventKitRawEvent] {
        [
            event("팀 회의", calendar: "work", item: "item-meeting", external: "ext-meeting",
                  from: at(7, 10), to: at(7, 11, 30), timeZone: "Asia/Seoul"),
            event("취소된 회의", calendar: "work", item: "item-cancelled", external: "ext-cancelled",
                  from: at(9, 13), to: at(9, 14), timeZone: "Asia/Seoul"),
            event("영어 수업", calendar: "work", item: "item-class", external: "ext-class",
                  from: at(8, 9), to: at(8, 10), repeats: true),
            // The 29th's class, moved to the 30th.
            event("영어 수업 보강", calendar: "work", item: "item-class", external: "ext-class",
                  from: at(30, 14), to: at(30, 15), timeZone: "Asia/Seoul", occurrence: at(29, 9), detached: true),
            event("제주 여행", calendar: "family", item: "item-trip", external: "ext-trip",
                  from: at(5), to: at(7, 23, 59, 59), allDay: true),
            event("치과", calendar: "work", item: "item-dentist", external: "ext-dentist",
                  from: at(11, 16), to: at(11, 17), timeZone: "Asia/Seoul"),
        ]
    }
}

/// A store with what an import before the copy left: in the work calendar a meeting with its
/// attendance, a cancelled meeting, a repeat's occurrence with a floating time, a detached occurrence
/// kept after it left Apple Calendar, and one replaced since (with its successor, which is no
/// import); in the family calendar a trip 메모 that was given a 카테고리 and a birthday whose link has
/// no identifier; and a block from an import with no link. A task already sits in 업무.
@MainActor
private final class MoveStore {
    let container: ModelContainer
    let owner: ScheduleStoreActor
    let work: LifeArea
    let family: LifeArea
    let travel: LifeArea
    let meeting: UUID
    let cancelledMeeting: UUID
    let englishClass: UUID
    let trip: UUID
    let birthday: UUID
    let makeUpClass: UUID
    let dentistReplaced: UUID
    let dentist: UUID
    let conference: UUID

    init() throws {
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(
                "LegacyCalendarMove", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
            )]
        )
        let context = container.mainContext
        context.autosaveEnabled = false
        owner = ScheduleStoreActor(modelContainer: container)
        let imported = MoveFixture.imported
        let workArea = LifeArea(name: "업무", sortOrder: 0, createdAt: imported)
        let familyArea = LifeArea(name: "가족", sortOrder: 1, createdAt: imported)
        let travelArea = LifeArea(name: "여행", sortOrder: 2, createdAt: imported)
        for area in [workArea, familyArea, travelArea] { context.insert(area) }
        context.insert(WorkItem(title: "보고서", sortOrder: 0, standaloneLifeArea: workArea, createdAt: imported))

        func block(
            _ title: String,
            from start: Date,
            to end: Date,
            kind: ScheduledBlockKind = .appleFixed,
            source: ScheduleApprovalSource = .calendarImport,
            semantics: ScheduleTimeSemantics = .zoned,
            zone: String? = "Asia/Seoul",
            dayKeys: (String, String)? = nil,
            availability: ScheduleAvailability = .busy,
            planState: ScheduledPlanState = .planned,
            locked: Bool = true,
            blocksPlanning: Bool = true,
            area: LifeArea? = nil,
            location: String? = nil,
            createdAt: Date = MoveFixture.imported
        ) -> ScheduledBlock {
            let value = ScheduledBlock(
                title: title,
                location: location,
                kind: kind,
                planState: planState,
                constraint: .hard,
                timeSemantics: semantics,
                availability: availability,
                approvalSource: source,
                plannedStart: start,
                plannedEnd: end,
                timeZoneIdentifier: zone,
                isAllDay: dayKeys != nil,
                allDayStartDateKey: dayKeys?.0,
                allDayEndDateKey: dayKeys?.1,
                isUserLocked: locked,
                blocksPlanning: blocksPlanning,
                approvedAt: createdAt,
                cancelledAt: planState == .cancelled ? createdAt : nil,
                lifeArea: area,
                createdAt: createdAt
            )
            context.insert(value)
            return value
        }
        func link(
            _ value: ScheduledBlock,
            external: String?,
            calendar: String = "fp-work",
            calendarTitle: String = "업무",
            series: String? = nil,
            occurrence: String,
            detachedOccurrence: Bool = false,
            detachedAt: Date? = nil
        ) {
            let link = ExternalEventLink(
                externalIdentifier: external,
                seriesKey: series,
                originalOccurrenceLocalDateKey: occurrence,
                isDetachedOccurrence: detachedOccurrence,
                acceptedContentHash: MoveFixture.hash,
                calendarFingerprint: calendar,
                calendarTitleSnapshot: calendarTitle,
                sourceTitleSnapshot: "iCloud",
                lastSeenAt: imported,
                sourceMissingAt: detachedAt,
                detachedAt: detachedAt,
                scheduledBlock: value,
                createdAt: imported,
                updatedAt: detachedAt ?? imported
            )
            context.insert(link)
            value.externalEventLink = link
        }
        let detached = MoveFixture.at(1, 9)

        let meetingBlock = block("팀 회의", from: MoveFixture.at(7, 10), to: MoveFixture.at(7, 11, 30), location: "회의실 3")
        // Every event EventKit returns has an occurrence date, so the import kept a single event's too.
        link(meetingBlock, external: "ext-meeting", occurrence: "2026-12-07")
        let cancelledBlock = block("취소된 회의", from: MoveFixture.at(9, 13), to: MoveFixture.at(9, 14),
                                   planState: .cancelled, blocksPlanning: false)
        link(cancelledBlock, external: "ext-cancelled", occurrence: "2026-12-09")
        let classBlock = block("영어 수업", from: MoveFixture.at(8, 9), to: MoveFixture.at(8, 10),
                               semantics: .floating, zone: nil)
        link(classBlock, external: "ext-class", series: "series-class", occurrence: "2026-12-08")
        let tripBlock = block("제주 여행", from: MoveFixture.at(5), to: MoveFixture.at(8),
                              semantics: .allDay, dayKeys: ("2026-12-05", "2026-12-08"),
                              blocksPlanning: false, area: travelArea)
        link(tripBlock, external: "ext-trip", calendar: "fp-family", calendarTitle: "가족", occurrence: "2026-12-05")
        let birthdayBlock = block("가족 생일", from: MoveFixture.at(12), to: MoveFixture.at(13),
                                  semantics: .allDay, dayKeys: ("2026-12-12", "2026-12-13"),
                                  availability: .free, blocksPlanning: false)
        link(birthdayBlock, external: nil, calendar: "fp-family", calendarTitle: "가족", occurrence: "2026-12-12")
        let makeUpBlock = block("영어 수업 보강", from: MoveFixture.at(30, 14), to: MoveFixture.at(30, 15),
                                kind: .maruneFixed, source: .directUser, locked: false)
        link(makeUpBlock, external: "ext-class", series: "series-class", occurrence: "2026-12-29",
             detachedOccurrence: true, detachedAt: detached)
        let dentistBlock = block("치과", from: MoveFixture.at(11, 17), to: MoveFixture.at(11, 18),
                                 kind: .maruneFixed, source: .directUser, locked: false, createdAt: detached)
        let replacedBlock = block("치과", from: MoveFixture.at(11, 16), to: MoveFixture.at(11, 17),
                                  kind: .maruneFixed, source: .directUser, planState: .superseded, locked: false)
        replacedBlock.supersededAt = detached
        replacedBlock.supersededByBlockID = dentistBlock.id
        replacedBlock.updatedAt = detached
        link(replacedBlock, external: "ext-dentist", occurrence: "2026-12-11", detachedAt: detached)
        let conferenceBlock = block("학회", from: MoveFixture.at(14, 13), to: MoveFixture.at(14, 17),
                                    kind: .maruneFixed)

        work = workArea
        family = familyArea
        travel = travelArea
        meeting = meetingBlock.id
        cancelledMeeting = cancelledBlock.id
        englishClass = classBlock.id
        trip = tripBlock.id
        birthday = birthdayBlock.id
        makeUpClass = makeUpBlock.id
        dentistReplaced = replacedBlock.id
        dentist = dentistBlock.id
        conference = conferenceBlock.id
        try context.save()
    }

    /// A 카테고리 for each calendar: 업무 for the work calendar and the import with no link.
    var categories: [String: UUID] {
        [MoveFixture.work: work.id, MoveFixture.family: family.id, MoveFixture.unknown: work.id]
    }

    func move(expected: LegacyCalendarCopies) async throws -> LegacyCalendarCopyMoveReceipt {
        try await owner.convertLegacyCalendarCopies(
            categories: categories,
            expected: expected,
            timeZone: MoveFixture.seoul,
            at: MoveFixture.now
        )
    }

    /// Tasks, blocks, block details, origins, links, records, and trust events, as stored.
    func counts() throws -> [Int] {
        let verification = ModelContext(container)
        return [
            try verification.fetchCount(FetchDescriptor<WorkItem>()),
            try verification.fetchCount(FetchDescriptor<ScheduledBlock>()),
            try verification.fetchCount(FetchDescriptor<ProjectWorkBlock>()),
            try verification.fetchCount(FetchDescriptor<ImportOrigin>()),
            try verification.fetchCount(FetchDescriptor<ExternalEventLink>()),
            try verification.fetchCount(FetchDescriptor<ExecutionRecord>()),
            try verification.fetchCount(FetchDescriptor<PlanningTrustEvent>()),
        ]
    }
}

@Suite("Earlier imports move")
@MainActor
struct LegacyCalendarCopyMoveTests {
    @Test("The earlier imports are read by calendar, with their timed and all-day counts")
    func readsByCalendar() async throws {
        let store = try MoveStore()
        let copies = try await store.owner.fetchLegacyCalendarCopies()

        #expect(copies.groups == [
            LegacyCalendarCopies.Group(id: MoveFixture.family, calendarTitle: "가족", timedCount: 0, allDayCount: 2),
            LegacyCalendarCopies.Group(id: MoveFixture.work, calendarTitle: "업무", timedCount: 5, allDayCount: 0),
            LegacyCalendarCopies.Group(id: MoveFixture.unknown, calendarTitle: nil, timedCount: 1, allDayCount: 0),
        ])
        // The successor of the replaced 치과 is no import.
        #expect(Set(copies.versions.map(\.blockID)) == [
            store.meeting, store.cancelledMeeting, store.englishClass, store.trip, store.birthday,
            store.makeUpClass, store.dentistReplaced, store.conference,
        ])
    }

    @Test("After the move no earlier import or link is left, every block validates, timed ones are 일정, 메모 keep their 카테고리, and records and history stay")
    func movesInPlace() async throws {
        let store = try MoveStore()
        let owner = store.owner
        _ = try await owner.logImportedAttendance(
            draft: AttendanceExecutionDraft(blockID: store.meeting, attended: true),
            expectedBlockUpdatedAt: MoveFixture.imported,
            at: MoveFixture.at(7, 12)
        )
        let recordsBefore = try await owner.fetchExecutionRecords(forBlockID: store.meeting, includeVoided: true)
        let trustBefore = try await owner.fetchPlanningTrustEvents(limit: 50).events
        let successorBefore = try await owner.fetchBlock(id: store.dentist)
        let before = Dictionary(uniqueKeysWithValues: try ModelContext(store.container)
            .fetch(FetchDescriptor<ScheduledBlock>())
            .map { ($0.id, ($0.plannedStart, $0.plannedEnd, $0.createdAt, $0.cancelledAt, $0.planState)) })
        #expect(recordsBefore.count == 1)

        let receipt = try await store.move(expected: try await owner.fetchLegacyCalendarCopies())

        #expect(receipt == LegacyCalendarCopyMoveReceipt(scheduleEntries: 5, memos: 2, replaced: 1, withoutOrigin: 2))
        #expect(try await owner.fetchLegacyCalendarCopies().isEmpty)
        let verification = ModelContext(store.container)
        #expect(try verification.fetchCount(FetchDescriptor<ExternalEventLink>()) == 0)

        // Every block validates, and so does the store as a whole.
        let blocks = try verification.fetch(FetchDescriptor<ScheduledBlock>())
        #expect(blocks.count == 9)
        for block in blocks {
            _ = try await owner.fetchBlock(id: block.id)
        }
        let reality = try await owner.captureOperationalReality(at: MoveFixture.now)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: reality).level == .healthy)
        let byID = Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, $0) })

        // Each timed block, planned or cancelled, is an 일정 of the calendar's 카테고리, at its own times.
        for id in [store.meeting, store.cancelledMeeting, store.englishClass, store.makeUpClass, store.conference] {
            let block = try #require(byID[id])
            let kept = try #require(before[id])
            let minutes = Int(block.plannedEnd.timeIntervalSince(block.plannedStart) / 60)
            let detail = try #require(block.projectWorkBlock)
            let item = try #require(detail.workItem)
            #expect(block.kind == .projectStepWork)
            #expect(block.constraint == .hard)
            #expect(block.availability == .busy)
            #expect(block.approvalSource == .directUser)
            #expect(block.isUserLocked)
            #expect(block.blocksPlanning)
            #expect(block.timeSemantics == .absolute)
            // A floating time is fixed in the zone the move was given.
            #expect(block.timeZoneIdentifier == "Asia/Seoul")
            #expect(block.estimatedMinutes == minutes)
            #expect(block.lifeArea?.id == store.work.id)
            #expect(block.activityCategory == nil)
            #expect(block.externalEventLink == nil)
            #expect(block.plannedStart == kept.0)
            #expect(block.plannedEnd == kept.1)
            #expect(block.createdAt == kept.2)
            #expect(block.cancelledAt == kept.3)
            #expect(block.planState == kept.4)
            #expect(block.updatedAt == MoveFixture.now)
            #expect(item.title == block.title)
            #expect(item.status == .notStarted)
            #expect(item.estimatedMinutes == minutes)
            #expect(item.project == nil)
            #expect(item.standaloneLifeArea?.id == store.work.id)
            #expect(item.createdAt == block.createdAt)
            #expect(detail.createdAt == block.createdAt)
            #expect(detail.estimatedMinutesSnapshot == minutes)
            #expect(item.isScheduleEntry)
            _ = try WorkItemDomainValidator.validate(item)
        }
        #expect(byID[store.meeting]?.location == "회의실 3")
        #expect(byID[store.cancelledMeeting]?.planState == .cancelled)
        #expect(byID[store.cancelledMeeting]?.cancelledAt == MoveFixture.imported)
        // The new tasks count up after the task already in 업무.
        let workOrders = try verification.fetch(FetchDescriptor<WorkItem>())
            .filter { $0.standaloneLifeArea?.id == store.work.id }
            .map(\.sortOrder)
            .sorted()
        #expect(workOrders == [0, 1, 2, 3, 4, 5])

        // Each all-day block is a 메모: the trip keeps the 카테고리 it was given, the birthday takes its
        // calendar's.
        for (id, area) in [(store.trip, store.travel.id), (store.birthday, store.family.id)] {
            let block = try #require(byID[id])
            let kept = try #require(before[id])
            #expect(try await owner.fetchBlock(id: id).isMaruneMemo)
            #expect(block.kind == .maruneFixed)
            #expect(block.approvalSource == .directUser)
            #expect(block.availability == .free)
            #expect(!block.isUserLocked)
            #expect(!block.blocksPlanning)
            #expect(block.isAllDay)
            #expect(block.lifeArea?.id == area)
            #expect(block.projectWorkBlock == nil)
            #expect(block.plannedStart == kept.0)
            #expect(block.plannedEnd == kept.1)
        }

        // The block replaced earlier only lost its link; its successor, no import, is as it was.
        let replaced = try #require(byID[store.dentistReplaced])
        #expect(replaced.kind == .maruneFixed)
        #expect(replaced.approvalSource == .directUser)
        #expect(replaced.planState == .superseded)
        #expect(replaced.supersededByBlockID == store.dentist)
        #expect(replaced.projectWorkBlock == nil)
        #expect(replaced.lifeArea == nil)
        #expect(try await owner.fetchBlock(id: store.dentist) == successorBefore)

        // Each link with the event's identifier is kept as the copy's key; the birthday's link had
        // none, and the conference no link.
        let origins = Dictionary(grouping: try verification.fetch(FetchDescriptor<ImportOrigin>()), by: \.originKey)
            .mapValues { $0.map(\.scheduledBlockID) }
        #expect(origins == [
            MoveFixture.key("ext-meeting"): [store.meeting],
            MoveFixture.key("ext-cancelled"): [store.cancelledMeeting],
            MoveFixture.key("ext-class", "2026-12-08"): [store.englishClass],
            MoveFixture.key("ext-class", "2026-12-29"): [store.makeUpClass],
            MoveFixture.key("ext-trip"): [store.trip],
            MoveFixture.key("ext-dentist"): [store.dentistReplaced],
        ])

        // Records stay as they were, and so do the earlier trust events; two are added.
        #expect(try await owner.fetchExecutionRecords(forBlockID: store.meeting, includeVoided: true) == recordsBefore)
        let trustAfter = try await owner.fetchPlanningTrustEvents(limit: 50).events
        #expect(trustAfter.count == trustBefore.count + 2)
        #expect(Array(trustAfter.dropFirst(2)) == trustBefore)
        let added = trustAfter.prefix(2)
        let schedule = added.compactMap { event -> PlanningTrustManualSchedulePayload? in
            if case .valid(.manualSchedule(let payload)) = event.decoded { return payload }
            return nil
        }
        let sources = added.compactMap { event -> PlanningTrustPlanningSourcePayload? in
            if case .valid(.planningSource(let payload)) = event.decoded { return payload }
            return nil
        }
        #expect(schedule.count == 1)
        #expect(sources.count == 1)
        #expect(Set(schedule.first?.mutations.map(\.blockID) ?? []) == [
            store.meeting, store.cancelledMeeting, store.englishClass, store.trip, store.birthday,
            store.makeUpClass, store.dentistReplaced, store.conference,
        ])
        #expect(schedule.first?.mutations.allSatisfy { $0.operation == .update } == true)
        #expect(sources.first?.mutations.count == 5)
        #expect(sources.first?.mutations.allSatisfy { $0.operation == .create } == true)
    }

    @Test("Copying the same events again through the copy's plan and write writes nothing")
    func copyingAgainWritesNothing() async throws {
        let store = try MoveStore()
        let owner = store.owner
        _ = try await store.move(expected: try await owner.fetchLegacyCalendarCopies())
        let counts = try store.counts()
        let events = try MoveFixture.sameEvents.map {
            try OutsideCalendarEvent(eventKit: $0, deviceTimeZone: MoveFixture.seoul)
        }
        let categories = ["work": store.work.id, "family": store.family.id]

        let plan = try CalendarCopyPlanner.plan(
            events: events,
            categories: categories,
            copiedOriginKeys: try await owner.importOriginKeys(),
            protectedTimeProvenances: []
        )
        #expect(plan.entries.isEmpty)
        #expect(plan.skipped == CalendarCopySkips(alreadyCopied: 6))

        // Even entries planned without the store's keys are left out by the write.
        let unchecked = try CalendarCopyPlanner.plan(
            events: events,
            categories: categories,
            copiedOriginKeys: [],
            protectedTimeProvenances: []
        )
        #expect(unchecked.entries.count == 6)
        let receipt = try await owner.copyScheduleEntries(unchecked.entries, at: MoveFixture.at(3, 9))
        #expect(receipt == CalendarCopyReceipt(scheduledBlockIDs: [], alreadyCopied: 6))
        #expect(try store.counts() == counts)
    }

    @Test("A move of what changed since it was read refuses and writes nothing")
    func changedSinceReadRefuses() async throws {
        let store = try MoveStore()
        let owner = store.owner
        let shown = try await owner.fetchLegacyCalendarCopies()
        _ = try await owner.setMemoCategory(
            id: store.birthday,
            lifeAreaID: store.family.id,
            expectedUpdatedAt: MoveFixture.imported,
            at: MoveFixture.at(1, 20)
        )
        let current = try await owner.fetchLegacyCalendarCopies()
        let counts = try store.counts()
        #expect(current != shown)

        await #expect(throws: LegacyCalendarCopyMoveError.changedSinceRead) {
            _ = try await store.move(expected: shown)
        }

        #expect(try store.counts() == counts)
        #expect(try await owner.fetchLegacyCalendarCopies() == current)
    }

    @Test("A move while a timer runs on an earlier import refuses and writes nothing")
    func runningTimerRefuses() async throws {
        let store = try MoveStore()
        let owner = store.owner
        _ = try await owner.startTimer(
            blockID: store.englishClass,
            expectedBlockUpdatedAt: MoveFixture.imported,
            deviceID: "device",
            at: MoveFixture.at(8, 9, 5)
        )
        let shown = try await owner.fetchLegacyCalendarCopies()
        let counts = try store.counts()

        await #expect(throws: LegacyCalendarCopyMoveError.timerRunning) {
            _ = try await store.move(expected: shown)
        }

        #expect(try store.counts() == counts)
        #expect(try await owner.fetchLegacyCalendarCopies() == shown)
    }
}
