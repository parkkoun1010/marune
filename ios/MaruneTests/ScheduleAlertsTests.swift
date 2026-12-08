import Foundation
import SwiftData
import Testing
@testable import Marune

/// Stands in for iOS: holds what it is asked to, and asks nobody.
@MainActor
private final class FakeAlertCenter: ScheduleAlertCenter {
    var current: ScheduleAlertPermission
    /// What the user answers when asked.
    var answer = ScheduleAlertPermission.allowed
    var pending: [String: ScheduleAlert] = [:]
    var delivered: Set<String> = []
    private(set) var timesAsked = 0
    private(set) var added: [String] = []
    private(set) var removed: [String] = []
    private(set) var runs = 0

    init(_ current: ScheduleAlertPermission = .allowed) {
        self.current = current
    }

    /// The alerts held, the nearest first.
    var held: [ScheduleAlert] {
        pending.values.sorted { ($0.fireDate, $0.title) < ($1.fireDate, $1.title) }
    }

    func permission() async -> ScheduleAlertPermission { current }

    func askPermission() async -> ScheduleAlertPermission {
        timesAsked += 1
        current = answer
        return answer
    }

    func pendingAlerts() async -> [ScheduleAlert] {
        runs += 1
        return Array(pending.values)
    }

    func add(_ alert: ScheduleAlert) async throws {
        added.append(alert.identifier)
        pending[alert.identifier] = alert
    }

    func removePending(_ identifiers: [String]) {
        removed += identifiers
        identifiers.forEach { pending[$0] = nil }
    }

    func deliveredIdentifiers() async -> [String] { Array(delivered) }

    func removeDelivered(_ identifiers: [String]) { delivered.subtract(identifiers) }
}

/// The store's blocks, read as the app reads them, or whatever a test puts in their place.
private actor AlertBlockSource {
    private let owner: ScheduleStoreActor
    private var replies: [@Sendable () async throws -> [ScheduleAlertBlock]] = []
    private(set) var reads = 0

    init(_ owner: ScheduleStoreActor) {
        self.owner = owner
    }

    func reply(_ replies: [@Sendable () async throws -> [ScheduleAlertBlock]]) {
        self.replies = replies
    }

    func read(_ now: Date) async throws -> [ScheduleAlertBlock] {
        reads += 1
        guard !replies.isEmpty else { return try await owner.fetchScheduleAlertBlocks(now: now) }
        return try await replies.removeFirst()()
    }
}

@MainActor
private struct AlertWorld {
    /// Monday 2026-12-07 09:00 in Seoul.
    nonisolated static let now = date(7, 9)
    nonisolated static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar
    }()

    let persistence: PersistenceController
    let owner: ScheduleStoreActor
    let center: FakeAlertCenter
    let source: AlertBlockSource
    let choiceStore: ScheduleAlertChoiceStore

    init(_ permission: ScheduleAlertPermission = .allowed) throws {
        persistence = try PersistenceController.preview()
        owner = persistence.planningOwner
        center = FakeAlertCenter(permission)
        source = AlertBlockSource(owner)
        choiceStore = ScheduleAlertChoiceStore(
            defaults: UserDefaults(suiteName: "ScheduleAlertsTests-\(UUID().uuidString)")!
        )
    }

    nonisolated static func date(_ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// The app's alerts, with `choices` picked before.
    func alerts(
        _ choices: ScheduleAlertChoices = ScheduleAlertChoices(),
        saveDelay: TimeInterval = 0.05
    ) -> ScheduleAlerts {
        choiceStore.save(choices)
        let source = source
        return ScheduleAlerts(
            center: center,
            choiceStore: choiceStore,
            readBlocks: { try await source.read($0) },
            calendar: { AlertWorld.calendar },
            now: { AlertWorld.now },
            saveDelay: saveDelay
        )
    }

    @discardableResult
    func schedule(_ title: String, at start: Date, location: String? = nil) async throws -> ScheduleBlockSnapshot {
        try await owner.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: title, location: location, plannedStart: start, plannedEnd: start.addingTimeInterval(3_600)
            ),
            at: Self.now
        )
    }

    func identifier(_ block: ScheduleBlockSnapshot) -> String {
        ScheduleAlertPlanner.identifier(forBlockID: block.id)
    }

    /// Saves a record of `block`, taken back when `voided`.
    func record(_ block: ScheduleBlockSnapshot, voided: Bool = false) throws {
        let context = ModelContext(persistence.container)
        let id = block.id
        let stored = try #require(try context.fetch(FetchDescriptor<ScheduledBlock>(
            predicate: #Predicate { $0.id == id }
        )).first)
        context.insert(ExecutionRecord(
            executionState: .completed, source: .manualDuration, scheduledBlockIDSnapshot: id,
            actualDurationSeconds: 3_600, titleSnapshot: block.title, originKind: block.kind,
            plannedStartSnapshot: block.plannedStart, plannedEndSnapshot: block.plannedEnd,
            finalizedAt: Self.now, voidedAt: voided ? Self.now : nil, scheduledBlock: stored, createdAt: Self.now
        ))
        try context.save()
    }
}

/// Whether `condition` comes true within `seconds`.
@MainActor
private func eventually(within seconds: Double = 5, _ condition: () async -> Bool) async -> Bool {
    let deadline = Date().addingTimeInterval(seconds)
    while Date() < deadline {
        if await condition() { return true }
        try? await Task.sleep(for: .milliseconds(20))
    }
    return await condition()
}

@MainActor
@Suite("Keeping iOS's alerts the same as the plan")
struct ScheduleAlertsTests {
    private typealias W = AlertWorld

    private let tenMinutes = ScheduleAlertChoices(schedule: .minutes10)

    @Test("At launch iOS gets the alerts of what the store holds")
    func setsWhatTheStoreHolds() async throws {
        let world = try W()
        let meeting = try await world.schedule("팀 회의", at: W.date(7, 15), location: "학교 도서관")
        let dinner = try await world.schedule("친구 저녁", at: W.date(8, 18, 30))
        await world.alerts(tenMinutes).setAgain().value
        #expect(world.center.held == [
            ScheduleAlert(
                identifier: world.identifier(meeting), fireDate: W.date(7, 14, 50),
                title: "팀 회의", body: "오후 3:00 시작, 학교 도서관"
            ),
            ScheduleAlert(
                identifier: world.identifier(dinner), fireDate: W.date(8, 18, 20),
                title: "친구 저녁", body: "오후 6:30 시작"
            ),
        ])
    }

    @Test("iOS never gets more than 64, and they are the nearest")
    func sixtyFour() async throws {
        let world = try W()
        for hour in 0 ..< 70 {
            try await world.schedule("\(hour)", at: W.date(8).addingTimeInterval(Double(hour) * 3_600))
        }
        await world.alerts(tenMinutes).setAgain().value
        #expect(world.center.held.map(\.title) == (0 ..< 64).map(String.init))
    }

    // MARK: while the app stays open

    @Test("A save sets them again by itself, and a cancelled block's alert is gone")
    func cancelled() async throws {
        let world = try W()
        let meeting = try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts(tenMinutes)
        alerts.watchSaves(of: world.persistence.container)
        await alerts.setAgain().value
        #expect(world.center.held.map(\.title) == ["팀 회의"])

        try await world.owner.cancelBlock(id: meeting.id, expectedUpdatedAt: meeting.updatedAt, at: W.now)
        #expect(await eventually { world.center.held.isEmpty })
    }

    @Test("A block moved to another time alerts for that time, and its old alert is gone", arguments: [true, false])
    func moved(inPlace: Bool) async throws {
        let world = try W()
        let meeting = try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts(tenMinutes)
        alerts.watchSaves(of: world.persistence.container)
        await alerts.setAgain().value

        let later = ScheduleBlockDraft(title: "팀 회의", plannedStart: W.date(7, 17), plannedEnd: W.date(7, 18))
        let after = inPlace
            ? try await world.owner.updateInternalBlock(
                id: meeting.id, expectedUpdatedAt: meeting.updatedAt, draft: later, at: W.now)
            : try await world.owner.supersedeInternalBlock(
                id: meeting.id, expectedUpdatedAt: meeting.updatedAt, replacement: later, at: W.now)
        #expect((after.id == meeting.id) == inPlace)
        #expect(await eventually { world.center.held.map(\.fireDate) == [W.date(7, 16, 50)] })
        #expect(world.center.held.map(\.identifier) == [world.identifier(after)])
        #expect(world.center.held.map(\.body) == ["오후 5:00 시작"])
    }

    @Test("A save of another screen's context counts too")
    func anotherContext() async throws {
        let world = try W()
        let meeting = try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts(tenMinutes)
        alerts.watchSaves(of: world.persistence.container)
        await alerts.setAgain().value

        try world.record(meeting)
        #expect(await eventually { world.center.held.isEmpty })
    }

    @Test("A burst of saves sets them once")
    func burst() async throws {
        let world = try W()
        let alerts = world.alerts(tenMinutes, saveDelay: 1)
        alerts.watchSaves(of: world.persistence.container)
        for hour in 0 ..< 10 {
            try await world.schedule("\(hour)", at: W.date(8, hour))
        }
        #expect(world.center.runs == 0)
        #expect(await eventually { world.center.held.count == 10 })
        try await Task.sleep(for: .seconds(1.5))
        #expect(world.center.runs == 1)
    }

    @Test("A save of another store does not set them")
    func anotherStore() async throws {
        let world = try W()
        let other = try PersistenceController.preview()
        let alerts = world.alerts(tenMinutes)
        alerts.watchSaves(of: world.persistence.container)
        try await other.planningOwner.createMaruneFixedBlock(
            ScheduleBlockDraft(title: "다른 저장소", plannedStart: W.date(8), plannedEnd: W.date(8, 1)), at: W.now
        )
        try await Task.sleep(for: .milliseconds(500))
        #expect(world.center.runs == 0)
    }

    // MARK: what is left alone

    @Test("Setting them again changes nothing when nothing changed")
    func unchanged() async throws {
        let world = try W()
        try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts(tenMinutes)
        await alerts.setAgain().value
        await alerts.setAgain().value
        #expect(world.center.added.count == 1)
        #expect(world.center.removed.isEmpty)
    }

    @Test("A new name takes the place of the old alert")
    func renamed() async throws {
        let world = try W()
        let meeting = try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts(tenMinutes)
        await alerts.setAgain().value
        _ = try await world.owner.updateInternalBlock(
            id: meeting.id, expectedUpdatedAt: meeting.updatedAt,
            draft: ScheduleBlockDraft(title: "주간 회의", plannedStart: W.date(7, 15), plannedEnd: W.date(7, 16)),
            at: W.now
        )
        await alerts.setAgain().value
        #expect(world.center.held.map(\.title) == ["주간 회의"])
        #expect(world.center.held.map(\.identifier) == [world.identifier(meeting)])
    }

    @Test("Only Marune's own requests are removed")
    func othersStay() async throws {
        let world = try W()
        let other = ScheduleAlert(identifier: "another", fireDate: W.date(9), title: "다른 알림", body: "")
        let stale = ScheduleAlert(
            identifier: ScheduleAlertPlanner.identifier(forBlockID: UUID()),
            fireDate: W.date(9), title: "없어진 일정", body: ""
        )
        world.center.pending = [other.identifier: other, stale.identifier: stale]
        world.center.delivered = ["another"]
        await world.alerts(tenMinutes).setAgain().value
        #expect(world.center.held == [other])
        #expect(world.center.removed == [stale.identifier])
        #expect(world.center.delivered == ["another"])
    }

    @Test("What was set stays when the store cannot be read")
    func readFails() async throws {
        let world = try W()
        try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts(tenMinutes)
        await alerts.setAgain().value
        await world.source.reply([{ throw ScheduleServiceError.persistenceFailure }])
        await alerts.setAgain().value
        #expect(world.center.held.map(\.title) == ["팀 회의"])
    }

    @Test("Two runs never cross: the later one has the last word")
    func runsDoNotCross() async throws {
        let world = try W()
        func block(_ title: String) -> ScheduleAlertBlock {
            ScheduleAlertBlock(
                id: UUID(), title: title, location: nil, kind: .maruneFixed, approvalSource: .directUser,
                planState: .planned, plannedStart: W.date(7, 15), isAllDay: false,
                allDayStartDateKey: nil, allDayEndDateKey: nil, hasRecord: false
            )
        }
        let (before, after) = (block("전"), block("후"))
        await world.source.reply([
            { try await Task.sleep(for: .milliseconds(300)); return [before] },
            { [after] },
        ])
        let alerts = world.alerts(tenMinutes)
        let first = alerts.setAgain()
        let second = alerts.setAgain()
        await first.value
        await second.value
        #expect(world.center.held.map(\.title) == ["후"])
    }

    // MARK: alerts already shown

    @Test("An alert already shown goes when its block is cancelled or moved, and stays otherwise")
    func deliveredAlerts() async throws {
        let world = try W()
        let kept = try await world.schedule("그대로", at: W.date(7, 9, 5))
        let cancelled = try await world.schedule("취소", at: W.date(7, 9, 5))
        let replaced = try await world.schedule("다른 시간", at: W.date(7, 9, 5))
        let moved = try await world.schedule("같은 일정의 다른 시간", at: W.date(7, 9, 5))
        world.center.delivered = Set([kept, cancelled, replaced, moved].map(world.identifier))
        try await world.owner.cancelBlock(id: cancelled.id, expectedUpdatedAt: cancelled.updatedAt, at: W.now)
        let later = ScheduleBlockDraft(title: "나중", plannedStart: W.date(7, 17), plannedEnd: W.date(7, 18))
        _ = try await world.owner.supersedeInternalBlock(
            id: replaced.id, expectedUpdatedAt: replaced.updatedAt, replacement: later, at: W.now)
        _ = try await world.owner.updateInternalBlock(
            id: moved.id, expectedUpdatedAt: moved.updatedAt, draft: later, at: W.now)
        await world.alerts(tenMinutes).setAgain().value
        #expect(world.center.delivered == [world.identifier(kept)])
    }

    // MARK: choices and permission

    @Test("The first choice other than 없음 asks iOS, once, and then the alerts are set")
    func asksOnce() async throws {
        let world = try W(.notAsked)
        try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts()
        await alerts.chooseSchedule(.minutes10)
        #expect(world.center.timesAsked == 1)
        #expect(alerts.permission == .allowed)
        #expect(!alerts.isBlocked)
        #expect(world.center.held.map(\.fireDate) == [W.date(7, 14, 50)])

        await alerts.chooseWork(.minutes5)
        await alerts.chooseMemo(.sameDay)
        await alerts.chooseSchedule(.hour1)
        #expect(world.center.timesAsked == 1)
        #expect(world.center.held.map(\.fireDate) == [W.date(7, 14)])
    }

    @Test("없음 asks nothing, and neither does setting them again")
    func offAsksNothing() async throws {
        let world = try W(.notAsked)
        let alerts = world.alerts()
        await alerts.chooseSchedule(.off)
        await alerts.chooseWork(.off)
        await alerts.chooseMemo(.off)
        await alerts.setAgain().value
        #expect(world.center.timesAsked == 0)
    }

    @Test("Each of the three choices asks, whichever is first")
    func anyChoiceAsks() async throws {
        for choose in [
            { @MainActor (alerts: ScheduleAlerts) in await alerts.chooseSchedule(.atStart) },
            { @MainActor (alerts: ScheduleAlerts) in await alerts.chooseWork(.atStart) },
            { @MainActor (alerts: ScheduleAlerts) in await alerts.chooseMemo(.dayBefore) },
        ] {
            let world = try W(.notAsked)
            await choose(world.alerts())
            #expect(world.center.timesAsked == 1)
        }
    }

    @Test("When iOS says no, nothing is set, the screen can say so, and the choice stays")
    func denied() async throws {
        let world = try W(.notAsked)
        world.center.answer = .denied
        try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts()
        await alerts.chooseSchedule(.minutes10)
        #expect(alerts.permission == .denied)
        #expect(alerts.isBlocked)
        #expect(alerts.choices.schedule == .minutes10)
        #expect(world.choiceStore.load().schedule == .minutes10)
        #expect(world.center.held.isEmpty)

        // Allowed in the Settings app, seen when Marune comes forward again.
        world.center.current = .allowed
        await alerts.setAgain().value
        #expect(!alerts.isBlocked)
        #expect(world.center.held.map(\.title) == ["팀 회의"])

        // And turned off there later.
        world.center.current = .denied
        await alerts.setAgain().value
        #expect(alerts.isBlocked)
        #expect(world.center.held.isEmpty)
    }

    @Test("With every choice at 없음 the screen says nothing about a no")
    func deniedWithNothingChosen() async throws {
        let world = try W(.denied)
        let alerts = world.alerts()
        await alerts.setAgain().value
        #expect(alerts.permission == .denied)
        #expect(!alerts.isBlocked)
    }

    @Test("Back at 없음 the alerts are gone, and the store is not read for them")
    func turnedOff() async throws {
        let world = try W()
        try await world.schedule("팀 회의", at: W.date(7, 15))
        let alerts = world.alerts(tenMinutes)
        await alerts.setAgain().value
        #expect(world.center.held.count == 1)
        let reads = await world.source.reads
        await alerts.chooseSchedule(.off)
        #expect(world.center.held.isEmpty)
        #expect(await world.source.reads == reads)
    }

    @Test("The choices are there at the next launch")
    func choicesAreKept() async throws {
        let world = try W()
        let alerts = world.alerts()
        await alerts.chooseSchedule(.minutes10)
        await alerts.chooseWork(.hour1)
        await alerts.chooseMemo(.dayBefore)
        let kept = ScheduleAlertChoices(schedule: .minutes10, work: .hour1, memo: .dayBefore)
        #expect(alerts.choices == kept)
        #expect(world.choiceStore.load() == kept)
        #expect(world.alerts(world.choiceStore.load()).choices == kept)
    }
}

@MainActor
@Suite("Reaching iOS")
struct ScheduleAlertSystemTests {
    @Test("Only the app's own store reaches iOS, unless a test's launch argument says so")
    func reachesIOS() {
        func reaches(ownStore: Bool, _ arguments: [String] = [], inUnitTests: Bool = false) -> Bool {
            ScheduleAlerts.reachesIOS(
                hasOwnStore: ownStore,
                arguments: ["Marune"] + arguments,
                environment: inUnitTests ? ["XCTestConfigurationFilePath": "/tmp/tests"] : [:]
            )
        }
        #expect(reaches(ownStore: true))
        #expect(!reaches(ownStore: false))
        #expect(!reaches(ownStore: false, ["-uiTestingInMemoryStore"]))
        #expect(reaches(ownStore: false, ["-uiTestingInMemoryStore", "-scheduleAlertsReachIOS"]))
        #expect(!reaches(ownStore: true, inUnitTests: true))
        #expect(!reaches(ownStore: false, ["-scheduleAlertsReachIOS"], inUnitTests: true))
    }

    /// iOS works out the instant itself, so this asks it for the next one.
    @Test("A request fires at its instant, in any zone and on any calendar of the device", arguments: [0, 1, 59, 3_600, 86_399])
    func trigger(_ seconds: Int) {
        let midnight = Calendar(identifier: .gregorian).startOfDay(for: Date()).addingTimeInterval(30 * 86_400)
        let date = midnight.addingTimeInterval(Double(seconds))
        let trigger = SystemScheduleAlertCenter.trigger(at: date)
        #expect(trigger.nextTriggerDate() == date)
        #expect(!trigger.repeats)
    }
}

@MainActor
@Suite("The blocks alerts read")
struct ScheduleAlertBlockReadTests {
    private typealias W = AlertWorld

    @Test("What an alert needs of a block, as it is stored")
    func stored() async throws {
        let world = try W()
        let meeting = try await world.schedule("팀 회의", at: W.date(7, 15), location: "학교 도서관")
        let dates = try MemoDateRange(firstDay: W.date(9), lastDay: W.date(11), timeZone: W.calendar.timeZone)
        let memo = try await world.owner.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: "제주 여행", plannedStart: dates.start, plannedEnd: dates.endExclusive, timeSemantics: .allDay,
                timeZoneIdentifier: dates.timeZoneIdentifier, allDayStartDateKey: dates.startDateKey,
                allDayEndDateKey: dates.endDateKeyExclusive, isUserLocked: false, blocksPlanningOverride: false
            ),
            at: W.now
        )
        let work = try await world.owner.createFlexibleWorkBlock(
            ScheduleBlockDraft(title: "자료 정리", plannedStart: W.date(7, 20), plannedEnd: W.date(7, 21)), at: W.now
        )
        let blocks = try await world.owner.fetchScheduleAlertBlocks(now: W.now)
        #expect(Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, $0) }) == [
            meeting.id: ScheduleAlertBlock(
                id: meeting.id, title: "팀 회의", location: "학교 도서관", kind: .maruneFixed,
                approvalSource: .directUser, planState: .planned, plannedStart: W.date(7, 15), isAllDay: false,
                allDayStartDateKey: nil, allDayEndDateKey: nil, hasRecord: false
            ),
            memo.id: ScheduleAlertBlock(
                id: memo.id, title: "제주 여행", location: nil, kind: .maruneFixed, approvalSource: .directUser,
                planState: .planned, plannedStart: W.date(9), isAllDay: true,
                allDayStartDateKey: "2026-12-09", allDayEndDateKey: "2026-12-12", hasRecord: false
            ),
            work.id: ScheduleAlertBlock(
                id: work.id, title: "자료 정리", location: nil, kind: .flexibleWork, approvalSource: .directUser,
                planState: .planned, plannedStart: W.date(7, 20), isAllDay: false,
                allDayStartDateKey: nil, allDayEndDateKey: nil, hasRecord: false
            ),
        ])
    }

    @Test("A standing record counts, and one taken back does not")
    func records() async throws {
        let world = try W()
        let done = try await world.schedule("끝낸 일", at: W.date(7, 15))
        let undone = try await world.schedule("기록을 지운 일", at: W.date(7, 16))
        let untouched = try await world.schedule("앞으로 할 일", at: W.date(7, 17))
        try world.record(done)
        try world.record(undone, voided: true)
        let blocks = try await world.owner.fetchScheduleAlertBlocks(now: W.now)
        #expect(Dictionary(uniqueKeysWithValues: blocks.map { ($0.id, $0.hasRecord) })
                == [done.id: true, undone.id: false, untouched.id: false])
    }

    @Test("A block that is not planned any more is read as that, and one long over is not read")
    func states() async throws {
        let world = try W()
        let cancelled = try await world.schedule("취소", at: W.date(7, 15))
        try await world.owner.cancelBlock(id: cancelled.id, expectedUpdatedAt: cancelled.updatedAt, at: W.now)
        try await world.schedule("지난주", at: W.date(1, 15))
        let blocks = try await world.owner.fetchScheduleAlertBlocks(now: W.now)
        #expect(blocks.map(\.planState) == [.cancelled])
        #expect(blocks.map(\.id) == [cancelled.id])
    }

    /// A 메모 made in Seoul is over there when its 9 in the morning comes in Los Angeles.
    @Test("A 메모 that is over where it was made is still read")
    func memoAbroad() async throws {
        let world = try W()
        let dates = try MemoDateRange(firstDay: W.date(6), lastDay: W.date(6), timeZone: W.calendar.timeZone)
        _ = try await world.owner.createMaruneFixedBlock(
            ScheduleBlockDraft(
                title: "엄마 생신", plannedStart: dates.start, plannedEnd: dates.endExclusive, timeSemantics: .allDay,
                timeZoneIdentifier: dates.timeZoneIdentifier, allDayStartDateKey: dates.startDateKey,
                allDayEndDateKey: dates.endDateKeyExclusive, isUserLocked: false, blocksPlanningOverride: false
            ),
            at: W.date(1)
        )
        let blocks = try await world.owner.fetchScheduleAlertBlocks(now: W.date(7, 1))
        #expect(blocks.map(\.title) == ["엄마 생신"])
    }
}
