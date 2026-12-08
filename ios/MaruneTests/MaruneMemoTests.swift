import Foundation
import SwiftData
import Testing
@testable import Marune

/// 2026-12-01, slice 2 of the Apple copy-once plan: a 메모 is Marune's own. Its detail renames it, moves
/// it to other dates, and deletes it, on the paths the detail calls, and a 메모 imported earlier is
/// refused until it is moved.
@MainActor
@Suite("A 메모 Marune owns")
struct MaruneMemoStoreTests {
    private let t0 = Date(timeIntervalSince1970: 1_788_500_000)

    private func at(_ minutes: Int) -> Date { t0.addingTimeInterval(Double(minutes) * 60) }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }

    /// The midnight that starts `day` of December 2026 in Seoul, and its key.
    private func day(_ day: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day))!
    }

    private func key(_ day: Int) -> String {
        ScheduleCalendarDateKey(date: self.day(day), calendar: calendar).canonicalValue
    }

    @MainActor
    private struct World {
        let persistence: PersistenceController
        let context: ModelContext
        let owner: ScheduleStoreActor
        let family: LifeArea
        let health: LifeArea

        init(now: Date) throws {
            persistence = try PersistenceController.preview()
            context = persistence.container.mainContext
            owner = persistence.planningOwner
            family = LifeArea(name: "가족", sortOrder: 0, createdAt: now)
            health = LifeArea(name: "건강", sortOrder: 1, createdAt: now)
            [family, health].forEach(context.insert)
            try context.save()
        }
    }

    /// A 메모 in the shape Marune keeps one, from `first` through `last` of December.
    @discardableResult
    private func memo(_ world: World, _ title: String, from first: Int, through last: Int) -> ScheduledBlock {
        let block = ScheduledBlock(
            title: title, kind: .maruneFixed, constraint: .hard, timeSemantics: .allDay, availability: .free,
            approvalSource: .directUser, plannedStart: day(first), plannedEnd: day(last + 1),
            timeZoneIdentifier: "Asia/Seoul", isAllDay: true, allDayStartDateKey: key(first),
            allDayEndDateKey: key(last + 1), isUserLocked: false, blocksPlanning: false, approvedAt: t0,
            lifeArea: world.family, createdAt: t0
        )
        world.context.insert(block)
        return block
    }

    /// A 메모 imported before 2026-12-01: an Apple all-day event, or one whose link was detached, which
    /// made it `.maruneFixed` and the user's.
    private func importedMemo(_ world: World, _ title: String, detached: Bool) -> ScheduledBlock {
        let block = ScheduledBlock(
            title: title, kind: detached ? .maruneFixed : .appleFixed, constraint: .hard, timeSemantics: .allDay,
            availability: .busy, approvalSource: detached ? .directUser : .calendarImport,
            plannedStart: day(5), plannedEnd: day(6), timeZoneIdentifier: "Asia/Seoul", isAllDay: true,
            allDayStartDateKey: key(5), allDayEndDateKey: key(6), blocksPlanning: false, approvedAt: t0,
            lifeArea: world.family, createdAt: t0
        )
        world.context.insert(block)
        world.context.insert(ExternalEventLink(
            externalIdentifier: "event-\(title)", acceptedContentHash: "hash",
            sourceMissingAt: detached ? t0 : nil, detachedAt: detached ? t0 : nil,
            scheduledBlock: block, createdAt: t0
        ))
        return block
    }

    /// Everything stored of a block but its name and its version.
    private func rest(_ block: ScheduleBlockSnapshot) -> [String] {
        [
            "\(block.kind)", "\(block.planState)", "\(block.constraint)", "\(block.timeSemantics)",
            "\(block.availability)", "\(block.approvalSource)",
            "\(block.plannedStart.timeIntervalSinceReferenceDate)",
            "\(block.plannedEnd.timeIntervalSinceReferenceDate)", "\(block.estimatedMinutes ?? -1)",
            block.timeZoneIdentifier ?? "-", "\(block.isAllDay)", block.allDayStartDateKey ?? "-",
            block.allDayEndDateKey ?? "-", "\(block.isUserLocked)", "\(block.blocksPlanning)",
            block.lifeAreaID?.uuidString ?? "-", block.notes ?? "-", block.location ?? "-",
            "\(block.hasExternalEventLink)", "\(block.createdAt.timeIntervalSinceReferenceDate)",
        ]
    }

    /// The calendar's source as the app builds it, which the detail's date change and delete go through.
    private func calendarSource(_ world: World) -> ScheduleCalendarDataSource {
        let now = t0
        return ScheduleCalendarDataSource(scheduleStore: world.owner, calendar: calendar, now: { now })
    }

    /// The days of December 1 to 19 whose 메모 the calendar shows `id` among.
    private func shownDays(_ id: UUID, _ world: World) async throws -> [Int] {
        let window = try await world.owner.fetchWeekSchedule(query: ScheduleQuery(start: day(1), end: day(20)))
        return ScheduleCalendarProjectionBuilder(context: ScheduleCalendarContext(calendar: calendar))
            .makePresentation(snapshot: window, dates: (1...19).map(day))
            .days
            .filter { $0.allDayBlocks.contains { $0.id == id } }
            .map(\.dateKey.day)
    }

    @Test("the detail renames a 메모 Marune owns, and only its name and its version change")
    func renamesTheMemo() async throws {
        let world = try World(now: t0)
        let birthday = memo(world, "엄마 생신", from: 5, through: 5)
        let other = memo(world, "월급날", from: 5, through: 5)
        try world.context.save()
        let handler = ScheduleBlockRenameHandler(scheduleStore: world.owner, calendar: calendar)
        let before = try await world.owner.fetchBlock(id: birthday.id)
        let otherBefore = try await world.owner.fetchBlock(id: other.id)

        #expect(before.isMaruneMemo)
        #expect(try await handler.canRename(before))
        let renamed = try await handler.rename(before, " 아빠 생신 ", at(10))

        #expect(renamed.title == "아빠 생신")
        #expect(renamed.updatedAt == at(10), "A later change in the detail is made against this version")
        #expect(rest(renamed) == rest(before))
        #expect(try await world.owner.fetchBlock(id: birthday.id) == renamed)
        #expect(try await world.owner.fetchBlock(id: other.id) == otherBefore)
        #expect(try await shownDays(birthday.id, world) == [5])

        // The same name writes nothing, and a name of only spaces is refused.
        #expect(try await handler.rename(renamed, "아빠 생신", at(20)) == renamed)
        await #expect(throws: ScheduleServiceError.scheduleTitleMustNotBeEmpty) {
            _ = try await handler.rename(renamed, "  ", at(30))
        }
        #expect(try await world.owner.fetchBlock(id: birthday.id) == renamed)
    }

    @Test("the detail moves a 메모 Marune owns to the days picked, its last day included")
    func movesTheMemo() async throws {
        let world = try World(now: t0)
        let trip = memo(world, "제주 여행", from: 5, through: 6)
        try world.context.save()
        let source = calendarSource(world)
        let change = try #require(source.changeMemoDates)
        let before = try await world.owner.fetchBlock(id: trip.id)
        #expect(try await shownDays(trip.id, world) == [5, 6])

        let dates = try MemoDateRange(
            firstDay: day(10).addingTimeInterval(12 * 3_600),
            lastDay: day(12).addingTimeInterval(12 * 3_600),
            timeZone: calendar.timeZone
        )
        let moved = try await change(before, dates, at(10))

        #expect(moved.allDayStartDateKey == "2026-12-10")
        #expect(moved.allDayEndDateKey == "2026-12-13")
        #expect(moved.plannedStart == day(10))
        #expect(moved.plannedEnd == day(13))
        #expect(moved.timeZoneIdentifier == "Asia/Seoul")
        #expect(moved.updatedAt == at(10))
        #expect(moved.title == before.title)
        #expect(moved.lifeAreaID == world.family.id, "The 카테고리 stays")
        #expect(moved.isMaruneMemo)
        #expect(moved.availability == .free)
        #expect(!moved.blocksPlanning)
        #expect(!moved.isUserLocked)
        #expect(try await shownDays(trip.id, world) == [10, 11, 12])
    }

    @Test("the detail deletes a 메모 Marune owns by cancelling its block, and the calendar no longer shows it")
    func deletesTheMemo() async throws {
        let world = try World(now: t0)
        let parcel = memo(world, "택배 도착", from: 8, through: 8)
        try world.context.save()
        let source = calendarSource(world)
        let cancel = try #require(source.cancelPlan)
        let before = try await world.owner.fetchBlock(id: parcel.id)
        #expect(try await shownDays(parcel.id, world) == [8])

        let deleted = try await cancel(before.id, before.updatedAt, at(10))

        #expect(deleted.planState == .cancelled)
        #expect(deleted.cancelledAt == at(10))
        #expect(try await shownDays(parcel.id, world).isEmpty)
    }

    @Test("a 메모 imported earlier is refused: no rename, no new dates, and the store keeps an Apple one's plan")
    func refusesAnEarlierImport() async throws {
        let world = try World(now: t0)
        let apple = importedMemo(world, "추석", detached: false)
        let detached = importedMemo(world, "개교기념일", detached: true)
        try world.context.save()
        let handler = ScheduleBlockRenameHandler(scheduleStore: world.owner, calendar: calendar)
        let source = calendarSource(world)
        let change = try #require(source.changeMemoDates)
        let dates = try MemoDateRange(firstDay: day(9), lastDay: day(9), timeZone: calendar.timeZone)

        for block in [apple, detached] {
            let stored = try await world.owner.fetchBlock(id: block.id)
            #expect(!stored.isMaruneMemo)
            #expect(try await handler.canRename(stored) == false)
            #expect(try await handler.rename(stored, "새 이름", at(10)) == stored)
            #expect(throws: ScheduleServiceError.externalBlockCannotBeEditedByScheduleService) {
                _ = try ScheduleBlockDraft(memo: stored, title: "새 이름")
            }
            await #expect(throws: ScheduleServiceError.externalBlockCannotBeEditedByScheduleService) {
                _ = try await change(stored, dates, at(10))
            }
            #expect(try await world.owner.fetchBlock(id: block.id) == stored)
        }

        // The store refuses an edit or a cancel of the Apple one itself.
        let stored = try await world.owner.fetchBlock(id: apple.id)
        await #expect(throws: ScheduleServiceError.externalBlockCannotBeEditedByScheduleService) {
            _ = try await world.owner.updateInternalBlock(
                id: stored.id,
                expectedUpdatedAt: stored.updatedAt,
                draft: ScheduleBlockDraft(
                    title: "새 이름", plannedStart: stored.plannedStart, plannedEnd: stored.plannedEnd,
                    timeSemantics: .allDay, allDayStartDateKey: stored.allDayStartDateKey,
                    allDayEndDateKey: stored.allDayEndDateKey, lifeAreaID: stored.lifeAreaID
                ),
                at: at(10)
            )
        }
        await #expect(throws: ScheduleServiceError.externalBlockCannotBeEditedByScheduleService) {
            _ = try await world.owner.cancelBlock(id: stored.id, expectedUpdatedAt: stored.updatedAt, at: at(10))
        }
        #expect(try await world.owner.fetchBlock(id: apple.id) == stored)

        // Its 카테고리 still changes.
        let moved = try await world.owner.setMemoCategory(
            id: apple.id, lifeAreaID: world.health.id, expectedUpdatedAt: stored.updatedAt, at: at(20)
        )
        #expect(moved.lifeAreaID == world.health.id)
        #expect(rest(moved).filter { $0 != world.health.id.uuidString }
            == rest(stored).filter { $0 != world.family.id.uuidString })
    }

    // MARK: - Made with + (2026-12-03)

    private enum Failure: Error { case save }

    /// What + › 메모 saves, from `first` through `last` of December.
    private func draft(
        _ title: String, from first: Int, through last: Int, in area: LifeArea? = nil
    ) throws -> ScheduleBlockDraft {
        ScheduleBlockDraft(
            memoTitled: title,
            dates: try MemoDateRange(firstDay: day(first), lastDay: day(last), timeZone: calendar.timeZone),
            lifeAreaID: area?.id
        )
    }

    private func make(
        _ world: World, _ title: String, from first: Int, through last: Int, in area: LifeArea? = nil
    ) async throws -> ScheduleBlockSnapshot {
        try await world.owner.createMaruneFixedBlock(
            draft(title, from: first, through: last, in: area), at: t0
        )
    }

    @Test("+ › 메모 makes the block a copied all-day event becomes, and one Trust record that says so")
    func makesTheBlockACopyMakes() async throws {
        let world = try World(now: t0)
        let receipt = try await world.owner.copyScheduleEntries([CalendarCopyEntry(
            originKey: "event", title: "제주 여행", location: nil, lifeAreaID: world.family.id,
            shape: .memo(try MemoDateRange(firstDay: day(5), lastDay: day(7), timeZone: calendar.timeZone))
        )], at: t0)
        let copied = try await world.owner.fetchBlock(id: try #require(receipt.scheduledBlockIDs.first))
        let recorded = try await world.owner.fetchPlanningTrustEvents().events.count

        let made = try await make(world, " 제주 여행 ", from: 5, through: 7, in: world.family)

        #expect(made.id != copied.id)
        #expect(made.title == copied.title)
        #expect(rest(made) == rest(copied))
        #expect(made.isMaruneMemo)
        #expect(made.updatedAt == t0)
        #expect(made.approvedAt == copied.approvedAt)
        #expect(made.activityCategoryID == nil)
        #expect(try await world.owner.fetchBlock(id: made.id) == made, "It reads back as it was made")
        #expect(try await shownDays(made.id, world) == [5, 6, 7])

        // It is the one new record, and no import's origin is kept for it.
        let events = try await world.owner.fetchPlanningTrustEvents().events
        #expect(events.count == recorded + 1)
        guard case .valid(.manualSchedule(let payload)) = try #require(events.first).decoded else {
            Issue.record("The record is not of a schedule made by hand")
            return
        }
        #expect(payload.mutations.map(\.blockID) == [made.id])
        #expect(payload.mutations.map(\.operation) == [.create])
        #expect(try await world.owner.importOriginKeys() == ["event"])
    }

    @Test("a 메모 made with + in no 카테고리 takes one, a new name, and new dates, and is deleted, as a copied one is")
    func changesAsACopiedOneDoes() async throws {
        let world = try World(now: t0)
        let source = calendarSource(world)
        var memo = try await make(world, "택배 도착", from: 8, through: 8)
        #expect(memo.isMaruneMemo)
        #expect(memo.lifeAreaID == nil)
        #expect(try await shownDays(memo.id, world) == [8])

        let category = try #require(source.changeCategory)
        #expect(try await category.choices(memo)?.map(\.id) == [world.family.id, world.health.id])
        memo = try await category.change(memo, world.health.id, at(10))
        #expect(memo.lifeAreaID == world.health.id)

        let rename = try #require(source.rename)
        #expect(try await rename.canRename(memo))
        memo = try await rename.rename(memo, "노트북 도착", at(20))
        #expect(memo.title == "노트북 도착")

        let changeDates = try #require(source.changeMemoDates)
        let dates = try MemoDateRange(firstDay: day(10), lastDay: day(12), timeZone: calendar.timeZone)
        memo = try await changeDates(memo, dates, at(30))
        #expect(memo.isMaruneMemo)
        #expect(memo.title == "노트북 도착")
        #expect(memo.lifeAreaID == world.health.id)
        #expect(try await shownDays(memo.id, world) == [10, 11, 12])

        let cancel = try #require(source.cancelPlan)
        let deleted = try await cancel(memo.id, memo.updatedAt, at(40))
        #expect(deleted.planState == .cancelled)
        #expect(try await shownDays(memo.id, world).isEmpty)
    }

    @Test("a 메모 made with + takes no planning time, and an 일정 goes on its day with nothing asked")
    func takesNoPlanningTime() async throws {
        let world = try World(now: t0)
        let calendar = calendar
        let now = day(7).addingTimeInterval(8 * 3_600)
        let planning = PlanningCommandDataSource(
            store: world.owner, calendar: calendar, currentTimeProvider: { now }
        )
        func resources() async throws -> ResourceModel {
            let loaded = try await planning.load(PlanningRequest(
                now: now, horizon: DateInterval(start: day(7), end: day(14))
            ))
            return try ResourceModelBuilder(calendar: calendar).build(from: loaded.build.snapshot)
        }
        let before = try await resources()

        let memo = try await make(world, "엄마 생신", from: 8, through: 9, in: world.family)

        #expect(memo.availability == .free)
        #expect(!memo.blocksPlanning)
        #expect(!memo.isUserLocked)
        #expect(memo.estimatedMinutes == nil)
        let after = try await resources()
        #expect(after.windows == before.windows, "The week is as free as it was")
        #expect(after.existingBlocks.allSatisfy { !$0.occupiesCapacity })

        let lunch = DirectScheduleWriteValues(
            plannedStart: day(8).addingTimeInterval(12 * 3_600),
            plannedEnd: day(8).addingTimeInterval(13 * 3_600),
            timeZoneIdentifier: "Asia/Seoul"
        )
        let loaded = try await planning.load(PlanningRequest(
            now: now, horizon: DirectAddConflictHorizon.interval(for: lunch, now: now, calendar: calendar)
        ))
        let result = try await world.owner.submitDirectScheduledWorkItem(
            workItem: WorkItemWriteValues(
                title: "점심 약속", notes: nil, status: .notStarted, estimatedMinutes: 60, isCritical: false,
                deadline: .none, placement: .standalone(lifeAreaID: world.family.id)
            ),
            schedule: lunch,
            conflictContext: DirectScheduleConflictContext(
                snapshot: loaded.build.snapshot,
                revisionScope: loaded.build.scope,
                persistenceRevision: loaded.build.persistenceRevision
            ),
            calendar: calendar,
            at: now
        )
        #expect(result.receipt != nil)
        #expect(result.review == nil)
    }

    @Test("a 메모 with no name, one in an archived 카테고리, and one whose save fails write nothing")
    func refusedMemoWritesNothing() async throws {
        let world = try World(now: t0)
        world.health.archivedAt = t0
        try world.context.save()
        let failing = ScheduleStoreActor(
            modelContainer: world.persistence.container, beforeSave: { throw Failure.save }
        )

        await #expect(throws: ScheduleServiceError.scheduleTitleMustNotBeEmpty) {
            _ = try await make(world, "  ", from: 5, through: 5)
        }
        await #expect(throws: ScheduleServiceError.cannotAssignScheduleToArchivedLifeArea) {
            _ = try await make(world, "건강 검진", from: 5, through: 5, in: world.health)
        }
        await #expect(throws: ScheduleServiceError.persistenceFailure) {
            _ = try await failing.createMaruneFixedBlock(
                draft("엄마 생신", from: 5, through: 5, in: world.family), at: t0
            )
        }

        let verification = ModelContext(world.persistence.container)
        #expect(try verification.fetchCount(FetchDescriptor<ScheduledBlock>()) == 0)
        #expect(try verification.fetchCount(FetchDescriptor<PlanningTrustEvent>()) == 0)
    }

    @Test("a 메모 made with + is the same after a backup and a restore, in a 카테고리 and in none")
    func survivesABackupAndARestore() async throws {
        let world = try World(now: t0)
        let memos = [
            try await make(world, "엄마 생신", from: 5, through: 5, in: world.family),
            try await make(world, "제주 여행", from: 8, through: 10),
        ]
        let snapshot = try await world.owner.captureOperationalReality(at: at(10))
        let report = try OperationalIntegrityEvaluator().evaluate(snapshot: snapshot)
        #expect(report.level == .healthy)

        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("marune-memo-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let external = root.appendingPathComponent("external", isDirectory: true)
        try FileManager.default.createDirectory(at: external, withIntermediateDirectories: true)
        let backup = try MaruneBackupService().createBackup(
            snapshot: snapshot, purpose: .portableBackup, integrityReport: report, destinationParent: external
        )
        let candidate = try await RestoreCandidateService(bootstrap: StoreGenerationBootstrap(maruneRoot: root))
            .importPortablePackage(from: backup.packageURL, at: at(10))
        let restored = try PersistenceController.temporaryDisk(at: candidate.stagingStoreURL)

        for memo in memos {
            let block = try await restored.planningOwner.fetchBlock(id: memo.id)
            #expect(block == memo)
            #expect(block.isMaruneMemo)
        }
    }
}

/// The days a 메모 covers, both ends included in the detail, stored as the validator reads an all-day
/// value: the start key and midnight, and the key and midnight of the day after the last.
@Suite("A 메모's dates")
struct MemoDateRangeTests {
    private let seoul = TimeZone(identifier: "Asia/Seoul")!

    private func time(_ day: Int, _ hour: Int, month: Int = 12, in zone: TimeZone) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar.date(from: DateComponents(year: 2026, month: month, day: day, hour: hour))!
    }

    @Test("the first and last day give the first key and the key of the day after the last, with their midnights")
    func inclusiveDaysGiveAnExclusiveEnd() throws {
        let three = try MemoDateRange(firstDay: time(5, 15, in: seoul), lastDay: time(7, 9, in: seoul), timeZone: seoul)
        #expect(three.startDateKey == "2026-12-05")
        #expect(three.endDateKeyExclusive == "2026-12-08")
        #expect(three.start == time(5, 0, in: seoul))
        #expect(three.endExclusive == time(8, 0, in: seoul))
        #expect(three.timeZoneIdentifier == "Asia/Seoul")

        // Days, not times: one day ends at the next midnight, a year's last day in the next year.
        let one = try MemoDateRange(firstDay: time(31, 23, in: seoul), lastDay: time(31, 0, in: seoul), timeZone: seoul)
        #expect([one.startDateKey, one.endDateKeyExclusive] == ["2026-12-31", "2027-01-01"])
        #expect(one.endExclusive.timeIntervalSince(one.start) == 86_400)

        // The validator takes it as an all-day value, and EventKit's normalizer reads the same days in it.
        let timing = try ScheduleValueValidator.normalizeTiming(
            plannedStart: three.start, plannedEnd: three.endExclusive, estimatedMinutes: nil,
            timeSemantics: .allDay, timeZoneIdentifier: three.timeZoneIdentifier,
            allDayStartDateKey: three.startDateKey, allDayEndDateKey: three.endDateKeyExclusive,
            deadline: nil, earliestStart: nil, latestEnd: nil
        )
        #expect(timing.isAllDay)
        let normalized = try EventKitAllDayRangeNormalizer.normalize(
            start: three.start, end: three.endExclusive, timeZone: seoul
        )
        #expect(normalized.startDateKey == three.startDateKey)
        #expect(normalized.endDateKeyExclusive == three.endDateKeyExclusive)
        #expect(normalized.canonicalStart == three.start)
        #expect(normalized.canonicalEndExclusive == three.endExclusive)

        // A last day before the first is refused.
        #expect(throws: ScheduleServiceError.invalidAllDayConfiguration) {
            _ = try MemoDateRange(firstDay: time(7, 9, in: seoul), lastDay: time(5, 9, in: seoul), timeZone: seoul)
        }
    }

    @Test("the days are read in the time zone given, a day of 23 hours too")
    func daysInTheTimeZone() throws {
        let newYork = TimeZone(identifier: "America/New_York")!
        // New York moves its clocks forward on March 8, 2026, so that day has 23 hours.
        let noon = time(8, 12, month: 3, in: newYork)
        let range = try MemoDateRange(firstDay: noon, lastDay: noon, timeZone: newYork)
        #expect([range.startDateKey, range.endDateKeyExclusive] == ["2026-03-08", "2026-03-09"])
        #expect(range.endExclusive.timeIntervalSince(range.start) == 23 * 3_600)
        #expect(range.timeZoneIdentifier == "America/New_York")
        // The same moment is March 9 in Seoul.
        let inSeoul = try MemoDateRange(firstDay: noon, lastDay: noon, timeZone: seoul)
        #expect([inSeoul.startDateKey, inSeoul.endDateKeyExclusive] == ["2026-03-09", "2026-03-10"])
    }
}
