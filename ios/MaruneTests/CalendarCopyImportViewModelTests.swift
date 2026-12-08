import Foundation
import SwiftData
import Testing
@testable import Marune

/// 2026-12-02, slice 6 of the Apple copy-once plan (`docs/APPLE_COPY_ONCE_PLAN.md`): 관리 › Apple
/// 캘린더에서 가져오기. EventKit is a fake, and the store is an in-memory one.
private enum ImportFixture {
    static let seoul = TimeZone(identifier: "Asia/Seoul")!

    /// The app's calendar on a device in Seoul whose weeks start on Sunday: the range still starts on
    /// Monday, as the app's weeks do.
    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = seoul
        calendar.firstWeekday = 1
        return calendar
    }

    /// Sunday 6 December 2026, 21:00, in the week that started on Monday 30 November.
    static let now = at(2026, 12, 6, 21)

    static func at(
        _ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, _ second: Int = 0
    ) -> Date {
        calendar.date(from: DateComponents(
            year: year, month: month, day: day, hour: hour, minute: minute, second: second
        ))!
    }

    static func key(_ identifier: String, _ occurrenceDateKey: String? = nil) -> String {
        OutsideCalendarEvent.originKey(
            source: "eventKit",
            identifier: identifier,
            occurrenceDateKey: occurrenceDateKey
        )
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
        repeats: Bool = false,
        status: String = "confirmed"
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
            occurrenceDate: start,
            title: title,
            notes: nil,
            location: nil,
            urlString: nil,
            start: start,
            end: end,
            timeZoneIdentifier: timeZone,
            isAllDay: allDay,
            availabilityRaw: "busy",
            statusRaw: status,
            isDetached: false,
            lastModifiedDate: nil,
            recurrenceRules: repeats
                ? [EventKitRecurrenceRuleValue(frequency: .weekly, interval: 1, firstDayOfTheWeek: 0)]
                : []
        )
    }

    /// The two calendars' events in the default range, as EventKit hands them over.
    static let events: [EventKitRawEvent] = [
        event("팀 회의", calendar: "work", item: "item-meeting", external: "ext-meeting",
              from: at(2026, 12, 7, 10), to: at(2026, 12, 7, 11), timeZone: "Asia/Seoul"),
        // All day from the 12th through the 14th.
        event("제주 여행", calendar: "family", item: "item-trip", external: "ext-trip",
              from: at(2026, 12, 12), to: at(2026, 12, 14, 23, 59, 59), allDay: true),
        event("영어 수업", calendar: "work", item: "item-class", external: "ext-class",
              from: at(2026, 12, 8, 9), to: at(2026, 12, 8, 10), repeats: true),
        event("영어 수업", calendar: "work", item: "item-class", external: "ext-class",
              from: at(2026, 12, 15, 9), to: at(2026, 12, 15, 10), repeats: true),
        event("취소된 회의", calendar: "work", item: "item-cancelled", external: "ext-cancelled",
              from: at(2026, 12, 9, 13), to: at(2026, 12, 9, 14), status: "canceled"),
        event("알림", calendar: "work", item: "item-zero", external: "ext-zero",
              from: at(2026, 12, 9, 15), to: at(2026, 12, 9, 15)),
        // One dinner that both calendars show.
        event("가족 저녁", calendar: "family", item: "item-dinner-f", external: "ext-dinner",
              from: at(2026, 12, 10, 19), to: at(2026, 12, 10, 21)),
        event("가족 저녁", calendar: "work", item: "item-dinner-w", external: "ext-dinner",
              from: at(2026, 12, 10, 19), to: at(2026, 12, 10, 21)),
        // First Run made a 보호 일정 from this series.
        event("연구실", calendar: "work", item: "item-lab", external: "ext-lab",
              from: at(2026, 12, 8, 14), to: at(2026, 12, 8, 17), repeats: true),
        // An earlier import copied this one.
        event("치과", calendar: "work", item: "item-dentist", external: "ext-dentist",
              from: at(2026, 12, 11, 16), to: at(2026, 12, 11, 17)),
        // Two the mapping cannot read: no identifier, and a time zone that does not exist.
        event("이름표 없음", calendar: "work", item: nil, external: nil,
              from: at(2026, 12, 9, 9), to: at(2026, 12, 9, 10)),
        event("시간대 오류", calendar: "family", item: "item-zone", external: "ext-zone",
              from: at(2026, 12, 9, 11), to: at(2026, 12, 9, 12), timeZone: "Mars/Olympus"),
    ]

    /// The keys of what the first import writes.
    static let copiedKeys: Set<String> = [
        key("ext-meeting"), key("ext-trip"), key("ext-class", "2026-12-08"), key("ext-class", "2026-12-15"),
        key("ext-dinner"),
    ]
}

/// A store with two active 카테고리 and an archived one, the origin of a copy made earlier, and a 보호
/// 일정 made from the lab series.
@MainActor
private final class ImportStore {
    struct Counts: Equatable {
        let scheduleEntries: Int
        let memos: Int
        let blocks: Int
        let origins: Set<String>
    }

    let container: ModelContainer
    let owner: ScheduleStoreActor
    let work: LifeArea
    let family: LifeArea
    let archived: LifeArea

    init() throws {
        let schema = Schema(versionedSchema: MaruneSchemaV11.self)
        container = try ModelContainer(
            for: schema,
            configurations: [ModelConfiguration(
                "CalendarCopyImport", schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none
            )]
        )
        let context = container.mainContext
        context.autosaveEnabled = false
        owner = ScheduleStoreActor(modelContainer: container)
        let earlier = ImportFixture.at(2026, 11, 1)
        work = LifeArea(name: "업무", sortOrder: 0, createdAt: earlier)
        family = LifeArea(name: "가족", sortOrder: 1, createdAt: earlier)
        archived = LifeArea(name: "예전", sortOrder: 2, createdAt: earlier)
        archived.archivedAt = earlier
        for area in [work, family, archived] { context.insert(area) }
        context.insert(ImportOrigin(
            originKey: ImportFixture.key("ext-dentist"), scheduledBlockID: UUID(), createdAt: earlier
        ))
        context.insert(RecurringTimePattern(try RecurringTimePatternValue(
            label: "연구실",
            kind: .fixedCommitment,
            weekdays: RecurringWeekdaySet(bitmask: 1 << 1),
            timeShape: .fixed(startMinute: 14 * 60, durationMinutes: 180),
            treatment: .unavailable,
            origin: .calendarConfirmed,
            provenance: RecurringTimePatternProvenance(
                providerRaw: "eventKit", calendarIdentifier: "work", eventIdentifier: "item-lab"
            ),
            createdAt: earlier
        )))
        try context.save()
    }

    func counts() throws -> Counts {
        let context = ModelContext(container)
        let blocks = try context.fetch(FetchDescriptor<ScheduledBlock>())
        return Counts(
            scheduleEntries: try context.fetch(FetchDescriptor<WorkItem>()).count(where: \.isScheduleEntry),
            memos: blocks.count(where: { $0.kind == .maruneFixed && $0.timeSemantics == .allDay }),
            blocks: blocks.count,
            origins: Set(try context.fetch(FetchDescriptor<ImportOrigin>()).map(\.originKey))
        )
    }
}

@Suite("관리's import from Apple Calendar")
@MainActor
struct CalendarCopyImportViewModelTests {
    private func makeAccess(status: CalendarEventAuthorizationStatus = .fullAccess) throws -> FakeCalendarEventAccess {
        FakeCalendarEventAccess(
            status: status,
            calendars: [
                try CalendarImportTestSupport.descriptor(id: "work", title: "업무"),
                try CalendarImportTestSupport.descriptor(id: "family", title: "가족"),
            ],
            events: ImportFixture.events
        )
    }

    private func makeModel(_ store: ImportStore, _ access: FakeCalendarEventAccess) -> CalendarCopyImportViewModel {
        CalendarCopyImportViewModel(
            eventAccess: access,
            store: store.owner,
            calendar: ImportFixture.calendar,
            now: { ImportFixture.now }
        )
    }

    /// A screen with both calendars chosen, each with its 카테고리.
    private func chosen(_ store: ImportStore, _ access: FakeCalendarEventAccess) async throws -> CalendarCopyImportViewModel {
        let model = makeModel(store, access)
        await model.start()
        #expect(model.phase == .choosing)
        for calendar in model.calendars {
            model.toggleCalendar(calendar)
        }
        model.setCategory(store.work.id, for: "work")
        model.setCategory(store.family.id, for: "family")
        #expect(model.canContinue)
        return model
    }

    @Test("Access is read and not asked for until the button asks")
    func accessIsAskedOnlyByTheButton() async throws {
        let store = try ImportStore()
        let access = try makeAccess(status: .notDetermined)
        let model = makeModel(store, access)

        await model.start()
        #expect(model.phase == .access(.notDetermined))
        var calls = await access.callSnapshot()
        #expect(calls.request == 0)
        #expect(calls.calendars == 0)

        await model.requestAccess()
        calls = await access.callSnapshot()
        #expect(calls.request == 1)
        #expect(model.phase == .choosing)
        #expect(model.calendars.map(\.calendarIdentifier) == ["family", "work"])
        // The active 카테고리 only, in 관리's order.
        #expect(model.lifeAreas.map(\.name) == ["업무", "가족"])
    }

    @Test("The range runs from this week's Monday to a year later, and four years at most")
    func defaultRange() async throws {
        let store = try ImportStore()
        let access = try makeAccess()
        let model = try await chosen(store, access)

        // Sunday evening is still the week that started on Monday 30 November.
        #expect(model.range == CalendarCaptureRangeDraft(
            inclusiveStartDate: ImportFixture.at(2026, 11, 30),
            inclusiveEndDate: ImportFixture.at(2027, 11, 29)
        ))
        await model.readSummary()
        let request = try #require(await access.callSnapshot().lastFetchRequest)
        #expect(request.rangeStart == ImportFixture.at(2026, 11, 30))
        #expect(request.rangeEnd == ImportFixture.at(2027, 11, 30))
        #expect(request.calendarIdentifiers == ["family", "work"])
        model.closeSummary()

        // An end past four years stops at the day before the same date four years on.
        #expect(model.latestRangeEnd == ImportFixture.at(2030, 11, 29))
        model.setRangeEnd(ImportFixture.at(2035, 1, 1, 9))
        #expect(model.range.inclusiveEndDate == ImportFixture.at(2030, 11, 29))
        #expect(try model.range.fetchRange(calendar: ImportFixture.calendar, timeZone: ImportFixture.seoul).end
                == ImportFixture.at(2030, 11, 30))
        // A start after the end takes the end with it.
        model.setRangeStart(ImportFixture.at(2031, 3, 4, 15))
        #expect(model.range == CalendarCaptureRangeDraft(
            inclusiveStartDate: ImportFixture.at(2031, 3, 4),
            inclusiveEndDate: ImportFixture.at(2031, 3, 4)
        ))
    }

    @Test("The summary counts what is copied and each reason the rest is left out, an unreadable event too")
    func summaryCounts() async throws {
        let store = try ImportStore()
        let access = try makeAccess()
        let model = try await chosen(store, access)
        let before = try store.counts()

        await model.readSummary()

        #expect(model.alert == nil)
        let summary = try #require(model.summary)
        #expect(summary == CalendarCopyImportSummary(
            scheduleEntries: 4,
            memos: 1,
            skipped: CalendarCopySkips(
                cancelled: 1,
                zeroLength: 1,
                madeIntoProtectedTime: 1,
                alreadyCopied: 1,
                inAnotherCalendar: 1,
                calendarWithoutCategory: 0
            ),
            unreadable: 2
        ))
        #expect(summary.skipRows == [
            .init(label: "이미 가져온 일정", count: 1),
            .init(label: "취소된 일정", count: 1),
            .init(label: "1분보다 짧은 일정", count: 1),
            .init(label: "보호 일정으로 만든 일정", count: 1),
            .init(label: "다른 캘린더에도 있는 일정", count: 1),
            .init(label: "읽지 못한 일정", count: 2),
        ])
        #expect(model.canImport)
        // Reading writes nothing.
        #expect(try store.counts() == before)
    }

    /// Slice 7: EventKit's read skips an event without a calendar or dates and counts it.
    @Test("Events EventKit could not read count with the ones the mapping could not, and the rest still copy")
    func eventKitUnreadableEventsAreCounted() async throws {
        let store = try ImportStore()
        let access = FakeCalendarEventAccess(
            calendars: [
                try CalendarImportTestSupport.descriptor(id: "work", title: "업무"),
                try CalendarImportTestSupport.descriptor(id: "family", title: "가족"),
            ],
            events: ImportFixture.events,
            unreadable: 3
        )
        let model = try await chosen(store, access)

        await model.readSummary()

        let summary = try #require(model.summary)
        // Two the mapping could not read, and three EventKit returned without a calendar or dates.
        #expect(summary.unreadable == 5)
        #expect(summary.skipRows.last == .init(label: "읽지 못한 일정", count: 5))
        #expect(summary.copies == 5)
        await model.importSummarized()
        #expect(model.phase == .finished(.copied(scheduleEntries: 4, memos: 1)))
    }

    @Test("가져오기 writes exactly what the summary counted")
    func writeEqualsSummary() async throws {
        let store = try ImportStore()
        let access = try makeAccess()
        let model = try await chosen(store, access)
        let before = try store.counts()
        await model.readSummary()
        let summary = try #require(model.summary)

        await model.importSummarized()

        #expect(model.alert == nil)
        #expect(model.phase == .finished(.copied(scheduleEntries: summary.scheduleEntries, memos: summary.memos)))
        #expect(model.summary == nil)
        let after = try store.counts()
        #expect(after.scheduleEntries == before.scheduleEntries + summary.scheduleEntries)
        #expect(after.memos == before.memos + summary.memos)
        #expect(after.blocks == before.blocks + summary.copies)
        #expect(after.origins == before.origins.union(ImportFixture.copiedKeys))
        #expect(after.origins.count == before.origins.count + summary.copies)
        if case .finished(let result) = model.phase {
            #expect(result.title == "가져왔어요")
            #expect(result.detail == "일정 4개, 메모 1개")
        }
    }

    @Test("A second import writes nothing and counts what was copied before")
    func secondImportWritesNothing() async throws {
        let store = try ImportStore()
        let access = try makeAccess()
        let first = try await chosen(store, access)
        await first.readSummary()
        await first.importSummarized()
        let afterFirst = try store.counts()

        let again = try await chosen(store, access)
        await again.readSummary()

        let summary = try #require(again.summary)
        #expect(summary.copies == 0)
        // The five copies, the dinner the other calendar shows, and the earlier copy.
        #expect(summary.skipped.alreadyCopied == 7)
        #expect(summary.skipRows.first == CalendarCopyImportSummary.SkipRow(label: "이미 가져온 일정", count: 7))
        #expect(!again.canImport)
        await again.importSummarized()
        #expect(again.phase == .choosing)
        #expect(try store.counts() == afterFirst)
    }

    @Test("A chosen calendar without a 카테고리 cannot go on")
    func calendarWithoutCategoryCannotGoOn() async throws {
        let store = try ImportStore()
        let access = try makeAccess()
        let model = makeModel(store, access)
        await model.start()
        for calendar in model.calendars {
            model.toggleCalendar(calendar)
        }
        model.setCategory(store.work.id, for: "work")

        #expect(!model.canContinue)
        await model.readSummary()
        #expect(model.summary == nil)
        #expect(await access.callSnapshot().events == 0)

        // An archived 카테고리 is not offered, and one picked earlier no longer counts.
        model.setCategory(store.archived.id, for: "family")
        #expect(!model.canContinue)

        model.setCategory(store.family.id, for: "family")
        #expect(model.canContinue)
        // Without the calendar, the rest goes on too.
        model.setCategory(nil, for: "family")
        model.toggleCalendar(try #require(model.calendars.first { $0.calendarIdentifier == "family" }))
        #expect(model.canContinue)
    }
}
