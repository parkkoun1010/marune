import Foundation
import SwiftData
import Testing
@testable import Marune

/// 2026-12-01, slice 4 of the Apple copy-once plan (`docs/APPLE_COPY_ONCE_PLAN.md`): the copy. Outside
/// events become 일정 and 메모 in the 카테고리 chosen for their calendar, what is left out is counted by
/// reason, and the store writes the entries in one save.
private enum CopyFixture {
    static let seoul = TimeZone(identifier: "Asia/Seoul")!
    static let now = at(1, 9)

    /// `hour:minute:second` on `day` December 2026, in Seoul.
    static func at(_ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = seoul
        return calendar.date(from: DateComponents(
            year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second
        ))!
    }

    static func event(
        _ title: String,
        calendar: String,
        item: String?,
        external: String?,
        from start: Date,
        to end: Date,
        timeZone: String? = nil,
        allDay: Bool = false,
        occurrence: Date? = nil,
        repeats: Bool = false,
        detached: Bool = false,
        status: String = "confirmed",
        location: String? = nil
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
            // EventKit gives a single event its start as its occurrence date.
            occurrenceDate: occurrence ?? start,
            title: title,
            notes: "옮기지 않는 메모",
            location: location,
            urlString: nil,
            start: start,
            end: end,
            timeZoneIdentifier: timeZone,
            isAllDay: allDay,
            availabilityRaw: "busy",
            statusRaw: status,
            isDetached: detached,
            lastModifiedDate: nil,
            recurrenceRules: repeats
                ? [EventKitRecurrenceRuleValue(frequency: .weekly, interval: 1, firstDayOfTheWeek: 0)]
                : []
        )
    }

    /// The mixed import, as EventKit hands it over. `work` and `shared` go to one 카테고리, `family` to
    /// another, and `subscribed` has none.
    static var raw: [EventKitRawEvent] {
        [
            event("팀 회의", calendar: "work", item: "item-meeting", external: "ext-meeting",
                  from: at(7, 10), to: at(7, 11, 30), timeZone: "Asia/Seoul", location: "  회의실 3 "),
            // All day from the 5th through the 7th, its end the last second of the 7th.
            event("제주 여행", calendar: "family", item: "item-trip", external: "ext-trip",
                  from: at(5), to: at(7, 23, 59, 59), allDay: true),
            event("영어 수업", calendar: "work", item: "item-class", external: "ext-class",
                  from: at(8, 9), to: at(8, 10), repeats: true),
            event("영어 수업", calendar: "work", item: "item-class", external: "ext-class",
                  from: at(15, 9), to: at(15, 10), repeats: true),
            event("영어 수업", calendar: "work", item: "item-class", external: "ext-class",
                  from: at(22, 9), to: at(22, 10), repeats: true),
            // The 29th's class, moved to the 30th.
            event("영어 수업 보강", calendar: "work", item: "item-class", external: "ext-class",
                  from: at(30, 14), to: at(30, 15), occurrence: at(29, 9), detached: true),
            event("취소된 회의", calendar: "work", item: "item-cancelled", external: "ext-cancelled",
                  from: at(9, 13), to: at(9, 14), status: "canceled"),
            event("알림", calendar: "work", item: "item-zero", external: "ext-zero",
                  from: at(9, 15), to: at(9, 15)),
            event("가족 저녁", calendar: "family", item: "item-dinner-f", external: "ext-dinner",
                  from: at(10, 19), to: at(10, 21)),
            event("가족 저녁", calendar: "shared", item: "item-dinner-s", external: "ext-dinner",
                  from: at(10, 19), to: at(10, 21)),
            event("가족 저녁", calendar: "subscribed", item: "item-dinner-x", external: "ext-dinner",
                  from: at(10, 19), to: at(10, 21)),
            // First Run made a 보호 일정 from this series; `shared` shows the same series.
            event("연구실", calendar: "work", item: "item-lab", external: "ext-lab",
                  from: at(8, 14), to: at(8, 17), repeats: true),
            event("연구실", calendar: "work", item: "item-lab", external: "ext-lab",
                  from: at(15, 14), to: at(15, 17), repeats: true),
            event("연구실", calendar: "shared", item: "item-lab-shared", external: "ext-lab",
                  from: at(8, 14), to: at(8, 17), repeats: true),
            event("치과", calendar: "work", item: "item-dentist", external: "ext-dentist",
                  from: at(11, 16), to: at(11, 17)),
            event("성탄절", calendar: "subscribed", item: "item-holiday", external: "ext-holiday",
                  from: at(25), to: at(25, 23, 59, 59), allDay: true),
            // No external identifier, and no title.
            event("   ", calendar: "family", item: "item-untitled", external: nil,
                  from: at(12, 8), to: at(12, 8, 30)),
        ]
    }

    static func events(_ raw: [EventKitRawEvent] = raw) throws -> [OutsideCalendarEvent] {
        try raw.map { try OutsideCalendarEvent(eventKit: $0, deviceTimeZone: seoul) }
    }

    static func key(_ identifier: String, _ occurrenceDateKey: String? = nil) -> String {
        OutsideCalendarEvent.originKey(
            source: "eventKit",
            identifier: identifier,
            occurrenceDateKey: occurrenceDateKey
        )
    }

    /// The lab series' 보호 일정 as First Run stores it, and one from another source naming the meeting.
    static let provenances = [
        RecurringTimePatternProvenance(providerRaw: "eventKit", calendarIdentifier: "work", eventIdentifier: "item-lab"),
        RecurringTimePatternProvenance(providerRaw: "fixture", calendarIdentifier: "work", eventIdentifier: "item-meeting"),
    ]

    static func plan(work: UUID, family: UUID, copied: Set<String>) throws -> CalendarCopyPlan {
        try CalendarCopyPlanner.plan(
            events: events(),
            categories: ["work": work, "family": family, "shared": work],
            copiedOriginKeys: copied,
            protectedTimeProvenances: provenances
        )
    }

    static func expectedEntries(work: UUID, family: UUID) throws -> [CalendarCopyEntry] {
        func scheduleEntry(
            _ key: String, _ title: String, _ area: UUID, _ start: Date, _ end: Date, location: String? = nil
        ) -> CalendarCopyEntry {
            CalendarCopyEntry(
                originKey: key, title: title, location: location, lifeAreaID: area,
                shape: .scheduleEntry(DirectScheduleWriteValues(
                    plannedStart: start, plannedEnd: end, timeZoneIdentifier: "Asia/Seoul"
                ))
            )
        }
        return [
            scheduleEntry(key("ext-meeting"), "팀 회의", work, at(7, 10), at(7, 11, 30), location: "회의실 3"),
            CalendarCopyEntry(
                originKey: key("ext-trip"), title: "제주 여행", location: nil, lifeAreaID: family,
                shape: .memo(try MemoDateRange(firstDay: at(5), lastDay: at(7), timeZone: seoul))
            ),
            scheduleEntry(key("ext-class", "2026-12-08"), "영어 수업", work, at(8, 9), at(8, 10)),
            scheduleEntry(key("ext-class", "2026-12-15"), "영어 수업", work, at(15, 9), at(15, 10)),
            scheduleEntry(key("ext-class", "2026-12-22"), "영어 수업", work, at(22, 9), at(22, 10)),
            scheduleEntry(key("ext-class", "2026-12-29"), "영어 수업 보강", work, at(30, 14), at(30, 15)),
            scheduleEntry(key("ext-dinner"), "가족 저녁", family, at(10, 19), at(10, 21)),
            scheduleEntry(key("item-untitled"), "제목 없는 일정", family, at(12, 8), at(12, 8, 30)),
        ]
    }

    static let mixedSkips = CalendarCopySkips(
        cancelled: 1,
        zeroLength: 1,
        madeIntoProtectedTime: 3,
        alreadyCopied: 1,
        inAnotherCalendar: 2,
        calendarWithoutCategory: 1
    )
}

@Suite("The copy's plan")
struct CalendarCopyPlannerTests {
    @Test("The origin key is the SHA-256 of its version, the source, the identifier, and a repeat's date")
    func originKey() {
        // "1:1" "8:eventKit" "5:EXT-1", then "10:2026-12-07"
        #expect(CopyFixture.key("EXT-1") == "0cc6858f3fd1772885ffc2674344d6a55f77bb0f2a3eb323f2c3fbcae7bd5adf")
        #expect(CopyFixture.key("EXT-1", "2026-12-07")
                == "a5d87c4d991ccc9a7e22a9fb96e0b878b450cb62b44ca3a7f74ddbdafdfb02f5")
    }

    @Test("An event EventKit returns becomes the outside event the copy reads")
    func mapsEventKitEvents() throws {
        let raw = CopyFixture.raw
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!

        let meeting = try OutsideCalendarEvent(eventKit: raw[0], deviceTimeZone: tokyo)
        #expect(meeting.source == "eventKit")
        #expect(meeting.identifier == "ext-meeting")
        #expect(meeting.provenanceIdentifier == "item-meeting")
        #expect(meeting.occurrenceDateKey == nil)
        #expect(meeting.timeZone.identifier == "Asia/Seoul")
        #expect(meeting.time == .timed(start: CopyFixture.at(7, 10), end: CopyFixture.at(7, 11, 30)))
        #expect(meeting.calendarKey == "work")
        #expect(meeting.calendarTitle == "work")
        #expect(meeting.title == "팀 회의")
        #expect(meeting.location == "  회의실 3 ")
        #expect(meeting.availability == .busy)
        #expect(!meeting.isCancelled)

        let trip = try OutsideCalendarEvent(eventKit: raw[1], deviceTimeZone: CopyFixture.seoul)
        #expect(trip.time == .allDay(firstDateKey: "2026-12-05", lastDateKey: "2026-12-07"))
        #expect(trip.timeZone.identifier == "Asia/Seoul")

        // A repeat's event with no zone of its own is read in the device's.
        let classOn15th = try OutsideCalendarEvent(eventKit: raw[3], deviceTimeZone: tokyo)
        #expect(classOn15th.timeZone.identifier == "Asia/Tokyo")
        #expect(classOn15th.occurrenceDateKey == "2026-12-15")

        let moved = try OutsideCalendarEvent(eventKit: raw[5], deviceTimeZone: CopyFixture.seoul)
        #expect(moved.occurrenceDateKey == "2026-12-29")
        #expect(moved.time == .timed(start: CopyFixture.at(30, 14), end: CopyFixture.at(30, 15)))

        #expect(try OutsideCalendarEvent(eventKit: raw[6], deviceTimeZone: CopyFixture.seoul).isCancelled)

        let untitled = try OutsideCalendarEvent(eventKit: raw[16], deviceTimeZone: CopyFixture.seoul)
        #expect(untitled.identifier == "item-untitled")
        #expect(untitled.provenanceIdentifier == "item-untitled")

        let anonymous = CopyFixture.event(
            "이름표 없음", calendar: "work", item: nil, external: nil,
            from: CopyFixture.at(3, 9), to: CopyFixture.at(3, 10)
        )
        #expect(throws: CalendarImportServiceError.eventFetchFailed) {
            _ = try OutsideCalendarEvent(eventKit: anonymous, deviceTimeZone: CopyFixture.seoul)
        }
    }

    @Test("A mixed import gives the exact entries and the count of each reason it leaves events out")
    func mixedImport() throws {
        let work = UUID()
        let family = UUID()
        let plan = try CopyFixture.plan(work: work, family: family, copied: [CopyFixture.key("ext-dentist")])
        let expected = try CopyFixture.expectedEntries(work: work, family: family)

        #expect(plan.entries == expected)
        #expect(plan.skipped == CopyFixture.mixedSkips)
        // The 메모's stored dates: midnight of the 5th, and the midnight after the 7th.
        guard case .memo(let dates) = try #require(plan.entries.dropFirst().first).shape else {
            Issue.record("the trip is not a 메모")
            return
        }
        #expect(dates.start == CopyFixture.at(5))
        #expect(dates.endExclusive == CopyFixture.at(8))
        #expect(dates.startDateKey == "2026-12-05")
        #expect(dates.endDateKeyExclusive == "2026-12-08")
        #expect(dates.timeZoneIdentifier == "Asia/Seoul")
    }

    @Test("An event shorter than a minute, and an all-day one with no day, count as zero length")
    func shorterThanAMinute() throws {
        let short = try OutsideCalendarEvent(
            eventKit: CopyFixture.event(
                "30초", calendar: "work", item: "item-short", external: "ext-short",
                from: CopyFixture.at(3, 9), to: CopyFixture.at(3, 9, 0, 30)
            ),
            deviceTimeZone: CopyFixture.seoul
        )
        let minute = try OutsideCalendarEvent(
            eventKit: CopyFixture.event(
                "1분", calendar: "work", item: "item-minute", external: "ext-minute",
                from: CopyFixture.at(3, 10), to: CopyFixture.at(3, 10, 1)
            ),
            deviceTimeZone: CopyFixture.seoul
        )
        let noDay = OutsideCalendarEvent(
            source: "other", identifier: "no-day", occurrenceDateKey: nil, provenanceIdentifier: "no-day",
            calendarKey: "work", calendarTitle: "work", title: "날 없음",
            time: .allDay(firstDateKey: "2026-12-04", lastDateKey: "2026-12-03"),
            timeZone: CopyFixture.seoul, location: nil, availability: .free, isCancelled: false
        )
        let plan = try CalendarCopyPlanner.plan(
            events: [short, minute, noDay],
            categories: ["work": UUID()],
            copiedOriginKeys: [],
            protectedTimeProvenances: []
        )
        #expect(plan.entries.map(\.title) == ["1분"])
        #expect(plan.skipped == CalendarCopySkips(zeroLength: 2))
    }

    @Test("An event a calendar without a 카테고리 shows counts as copied from another calendar, in any order")
    func noCategoryCountsLast() throws {
        let events = try CopyFixture.events([CopyFixture.raw[10], CopyFixture.raw[9], CopyFixture.raw[15]])
        let plan = try CalendarCopyPlanner.plan(
            events: events,
            categories: ["shared": UUID()],
            copiedOriginKeys: [],
            protectedTimeProvenances: []
        )
        #expect(plan.entries.map(\.originKey) == [CopyFixture.key("ext-dinner")])
        #expect(plan.skipped == CalendarCopySkips(inAnotherCalendar: 1, calendarWithoutCategory: 1))
    }

    @Test("An untitled all-day event becomes 제목 없는 메모, and an untitled timed one 제목 없는 일정")
    func untitledTitles() throws {
        let events = try CopyFixture.events([
            CopyFixture.event(
                "  ", calendar: "work", item: "item-untitled-day", external: "ext-untitled-day",
                from: CopyFixture.at(4), to: CopyFixture.at(4, 23, 59, 59), allDay: true
            ),
            CopyFixture.raw[16],
        ])
        let plan = try CalendarCopyPlanner.plan(
            events: events,
            categories: ["work": UUID(), "family": UUID()],
            copiedOriginKeys: [],
            protectedTimeProvenances: []
        )
        #expect(plan.entries.map(\.title) == ["제목 없는 메모", "제목 없는 일정"])
        guard case .memo = try #require(plan.entries.first).shape else {
            Issue.record("the untitled all-day event is not a 메모")
            return
        }
    }
}

private enum CopyFailure: Error { case save }

/// A store with the two 카테고리, a task already in the first, and the origin of a copy made earlier.
@MainActor
private final class CopyStore {
    let container: ModelContainer
    let context: ModelContext
    let owner: ScheduleStoreActor
    let work: LifeArea
    let family: LifeArea

    init(beforeSave: ScheduleStoreActor.BeforeSaveHook? = nil) throws {
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(
                "CalendarCopy", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
            )]
        )
        context = container.mainContext
        context.autosaveEnabled = false
        owner = ScheduleStoreActor(modelContainer: container, beforeSave: beforeSave)
        let earlier = CopyFixture.at(1)
        work = LifeArea(name: "업무", sortOrder: 0, createdAt: earlier)
        family = LifeArea(name: "가족", sortOrder: 1, createdAt: earlier)
        context.insert(work)
        context.insert(family)
        context.insert(WorkItem(title: "보고서", sortOrder: 0, standaloneLifeArea: work, createdAt: earlier))
        context.insert(ImportOrigin(
            originKey: CopyFixture.key("ext-dentist"), scheduledBlockID: UUID(), createdAt: earlier
        ))
        try context.save()
    }

    func plan() async throws -> CalendarCopyPlan {
        try CopyFixture.plan(work: work.id, family: family.id, copied: try await owner.importOriginKeys())
    }

    /// Tasks, blocks, block details, origins, and trust events, as stored.
    func counts() throws -> [Int] {
        let verification = ModelContext(container)
        return [
            try verification.fetchCount(FetchDescriptor<WorkItem>()),
            try verification.fetchCount(FetchDescriptor<ScheduledBlock>()),
            try verification.fetchCount(FetchDescriptor<ProjectWorkBlock>()),
            try verification.fetchCount(FetchDescriptor<ImportOrigin>()),
            try verification.fetchCount(FetchDescriptor<PlanningTrustEvent>()),
        ]
    }
}

@Suite("The copy's write")
@MainActor
struct CalendarCopyStoreTests {
    @Test("Each entry is written as + › 일정 or a 메모 writes it, every block validates, and each 일정 reads as one")
    func writesTheShapes() async throws {
        let store = try CopyStore()
        let plan = try await store.plan()
        #expect(plan.skipped == CopyFixture.mixedSkips)

        let receipt = try await store.owner.copyScheduleEntries(plan.entries, at: CopyFixture.now)

        #expect(receipt.scheduledBlockIDs.count == 8)
        #expect(receipt.alreadyCopied == 0)
        for id in receipt.scheduledBlockIDs {
            _ = try await store.owner.fetchBlock(id: id)
        }
        let reality = try await store.owner.captureOperationalReality(at: CopyFixture.now)
        #expect(try OperationalIntegrityEvaluator().evaluate(snapshot: reality).level == .healthy)

        let verification = ModelContext(store.container)
        let blocks = Dictionary(uniqueKeysWithValues: try verification.fetch(FetchDescriptor<ScheduledBlock>()).map {
            ($0.id, $0)
        })
        for (entry, id) in zip(plan.entries, receipt.scheduledBlockIDs) {
            let block = try #require(blocks[id])
            #expect(block.title == entry.title)
            #expect(block.location == entry.location)
            #expect(block.lifeArea?.id == entry.lifeAreaID)
            #expect(block.activityCategory == nil)
            #expect(block.planState == .planned)
            #expect(block.approvalSource == .directUser)
            #expect(block.createdAt == CopyFixture.now)
            switch entry.shape {
            case .scheduleEntry(let schedule):
                let minutes = Int(schedule.plannedEnd.timeIntervalSince(schedule.plannedStart) / 60)
                let detail = try #require(block.projectWorkBlock)
                let item = try #require(detail.workItem)
                #expect(block.kind == .projectStepWork)
                #expect(block.constraint == .hard)
                #expect(block.availability == .busy)
                #expect(block.isUserLocked)
                #expect(block.blocksPlanning)
                #expect(block.timeSemantics == .absolute)
                #expect(block.plannedStart == schedule.plannedStart)
                #expect(block.plannedEnd == schedule.plannedEnd)
                #expect(block.timeZoneIdentifier == "Asia/Seoul")
                #expect(block.estimatedMinutes == minutes)
                #expect(detail.estimatedMinutesSnapshot == minutes)
                #expect(item.title == entry.title)
                #expect(item.estimatedMinutes == minutes)
                #expect(item.status == .notStarted)
                #expect(item.project == nil)
                #expect(item.standaloneLifeArea?.id == entry.lifeAreaID)
                #expect(item.createdAt == block.createdAt)
                #expect(detail.createdAt == block.createdAt)
                #expect(item.isScheduleEntry)
                _ = try WorkItemDomainValidator.validate(item)
            case .memo(let dates):
                #expect(try await store.owner.fetchBlock(id: id).isMaruneMemo)
                #expect(block.kind == .maruneFixed)
                #expect(block.isAllDay)
                #expect(block.timeSemantics == .allDay)
                #expect(block.plannedStart == dates.start)
                #expect(block.plannedEnd == dates.endExclusive)
                #expect(block.allDayStartDateKey == dates.startDateKey)
                #expect(block.allDayEndDateKey == dates.endDateKeyExclusive)
                #expect(block.timeZoneIdentifier == dates.timeZoneIdentifier)
                #expect(block.availability == .free)
                #expect(block.constraint == .hard)
                #expect(!block.isUserLocked)
                #expect(!block.blocksPlanning)
                #expect(block.estimatedMinutes == nil)
                #expect(block.projectWorkBlock == nil)
                #expect(block.routineOccurrence == nil)
                #expect(block.externalEventLink == nil)
            }
        }

        // One origin for each block, beside the earlier copy's.
        let origins = Dictionary(grouping: try verification.fetch(FetchDescriptor<ImportOrigin>()), by: \.originKey)
        #expect(origins.values.map(\.count).reduce(0, +) == 9)
        for (entry, id) in zip(plan.entries, receipt.scheduledBlockIDs) {
            #expect(origins[entry.originKey]?.map(\.scheduledBlockID) == [id])
            #expect(origins[entry.originKey]?.first?.createdAt == CopyFixture.now)
        }

        // The order after each 카테고리's tasks counts up from the task already there.
        let items = try verification.fetch(FetchDescriptor<WorkItem>())
        let workOrders = items.filter { $0.standaloneLifeArea?.id == store.work.id }.map(\.sortOrder).sorted()
        let familyOrders = items.filter { $0.standaloneLifeArea?.id == store.family.id }.map(\.sortOrder).sorted()
        #expect(workOrders == [0, 1, 2, 3, 4, 5])
        #expect(familyOrders == [0, 1])

        // One planningSource event with the seven new tasks, and one manualSchedule event creating the
        // eight blocks.
        let events = try await store.owner.fetchPlanningTrustEvents(limit: 50).events
        #expect(events.count == 2)
        let manual = events.compactMap { event -> PlanningTrustManualSchedulePayload? in
            if case .valid(.manualSchedule(let payload)) = event.decoded { return payload }
            return nil
        }
        let sources = events.compactMap { event -> PlanningTrustPlanningSourcePayload? in
            if case .valid(.planningSource(let payload)) = event.decoded { return payload }
            return nil
        }
        #expect(manual.count == 1)
        #expect(sources.count == 1)
        #expect(Set(manual.first?.mutations.map(\.blockID) ?? []) == Set(receipt.scheduledBlockIDs))
        #expect(manual.first?.mutations.allSatisfy { $0.operation == .create } == true)
        #expect(sources.first?.mutations.count == 7)
        #expect(sources.first?.mutations.allSatisfy { $0.operation == .create } == true)
    }

    @Test("Copying the same events again writes nothing")
    func copyingAgainWritesNothing() async throws {
        let store = try CopyStore()
        let plan = try await store.plan()
        _ = try await store.owner.copyScheduleEntries(plan.entries, at: CopyFixture.now)
        let counts = try store.counts()

        // The same entries again: the store holds every origin key by now.
        let again = try await store.owner.copyScheduleEntries(plan.entries, at: CopyFixture.at(2, 9))
        #expect(again == CalendarCopyReceipt(scheduledBlockIDs: [], alreadyCopied: 8))
        #expect(try store.counts() == counts)

        // A new plan of the same events copies nothing, and says why.
        let replanned = try await store.plan()
        #expect(replanned.entries.isEmpty)
        #expect(replanned.skipped == CalendarCopySkips(
            cancelled: 1,
            zeroLength: 1,
            madeIntoProtectedTime: 3,
            alreadyCopied: 11,
            inAnotherCalendar: 0,
            calendarWithoutCategory: 1
        ))
    }

    @Test("A copy whose save fails writes nothing")
    func failingSaveWritesNothing() async throws {
        let store = try CopyStore(beforeSave: { throw CopyFailure.save })
        let plan = try await store.plan()
        let before = try store.counts()

        await #expect(throws: DirectAddMutationError.persistenceFailure) {
            _ = try await store.owner.copyScheduleEntries(plan.entries, at: CopyFixture.now)
        }

        #expect(try store.counts() == before)
        #expect(try await store.owner.importOriginKeys() == [CopyFixture.key("ext-dentist")])
    }

    @Test("A copy that fails part way, at a 카테고리 archived since the plan, writes nothing")
    func failurePartWayWritesNothing() async throws {
        let store = try CopyStore()
        let plan = try await store.plan()
        store.family.archivedAt = CopyFixture.now
        try store.context.save()
        let before = try store.counts()

        // The meeting comes first and is in `work`; the trip after it is in `family`.
        await #expect(throws: ScheduleServiceError.cannotAssignScheduleToArchivedLifeArea) {
            _ = try await store.owner.copyScheduleEntries(plan.entries, at: CopyFixture.now)
        }
        #expect(try store.counts() == before)
        // Nothing of it stays in the store's own context either.
        #expect(try await store.owner.importOriginKeys() == [CopyFixture.key("ext-dentist")])
    }
}

/// The scale check the plan asks for: 3,000 events copied, and the planning load the app runs (계획
/// 세우기's) before and after. It reports times and judges none, so it runs only when asked:
/// `TEST_RUNNER_MARUNE_MEASURE_CALENDAR_COPY=1 xcodebuild test ...`.
@Suite("The copy at scale")
@MainActor
struct CalendarCopyScaleTests {
    @Test(
        "3,000 events are copied, and the planning load is timed before and after",
        .enabled(if: ProcessInfo.processInfo.environment["MARUNE_MEASURE_CALENDAR_COPY"] == "1")
    )
    func copiesThreeThousandEvents() async throws {
        // Thursday morning of a week with sleep, classes, routines, and tasks.
        let journey = try await PersonalMVPJourney.open()
        defer { journey.close() }
        try await journey.typicalWeek()
        let work = try await journey.area("업무")
        let life = try await journey.area("생활")
        try await journey.routine("운동", area: life, minutes: 45, occurrencesPerWeek: 3)
        try await journey.routine("독서", area: life, minutes: 30, occurrencesPerWeek: 4)
        _ = try await journey.workItem("보고서", minutes: 90, area: work)
        _ = try await journey.workItem("발표 준비", minutes: 60, area: work)
        let owner = journey.persistence.planningOwner
        let clock = ContinuousClock()

        func timedLoad() async throws -> Duration {
            let started = clock.now
            _ = try await journey.dataSource.load(journey.request)
            return clock.now - started
        }
        var loadsBefore: [Duration] = []
        for _ in 0 ..< 3 { loadsBefore.append(try await timedLoad()) }

        // A year from the week's Monday: on each day up to nine 45-minute events from 08:00, every
        // tenth one all day instead, in three calendars.
        let monday = PersonalMVPJourney.date(day: 2, hour: 0)
        let calendars = ["work", "school", "personal"]
        let raw = (0 ..< 3_000).map { index -> EventKitRawEvent in
            let day = monday.addingTimeInterval(Double(index % 365) * 86_400)
            let start = day.addingTimeInterval(Double(8 + index / 365) * 3_600)
            let allDay = index % 10 == 0
            return CopyFixture.event(
                "일정 \(index)", calendar: calendars[index % 3], item: "item-\(index)", external: "ext-\(index)",
                from: allDay ? day : start,
                to: allDay ? day.addingTimeInterval(86_399) : start.addingTimeInterval(45 * 60),
                allDay: allDay
            )
        }

        var started = clock.now
        let events = try raw.map {
            try OutsideCalendarEvent(eventKit: $0, deviceTimeZone: PersonalMVPJourney.calendar.timeZone)
        }
        let mapping = clock.now - started
        started = clock.now
        let plan = try CalendarCopyPlanner.plan(
            events: events,
            categories: ["work": work, "school": work, "personal": life],
            copiedOriginKeys: try await owner.importOriginKeys(),
            protectedTimeProvenances: []
        )
        let planning = clock.now - started
        started = clock.now
        let receipt = try await owner.copyScheduleEntries(plan.entries, at: journey.now)
        let copy = clock.now - started

        var loadsAfter: [Duration] = []
        for _ in 0 ..< 3 { loadsAfter.append(try await timedLoad()) }

        print(
            "CALENDAR-COPY-SCALE events=\(raw.count) written=\(receipt.scheduledBlockIDs.count)",
            "map=\(mapping) plan=\(planning) copy=\(copy)",
            "loadBefore=\(loadsBefore) loadAfter=\(loadsAfter)"
        )
        #expect(plan.entries.count == 3_000)
        #expect(receipt.scheduledBlockIDs.count == 3_000)
    }
}
