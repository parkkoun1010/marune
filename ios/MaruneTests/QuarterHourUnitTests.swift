import Foundation
import SwiftData
import Testing
@testable import Marune

/// One 15-minute unit (step 1 S12, 박건 2026-11-25: "모든 시간 단위의 최소를 15분으로 통일하는게 좋을 것
/// 같긴해"): every start Marune proposes is on :00, :15, :30, or :45, and a plan starts at the next
/// quarter hour instead of the next minute. The lengths it places keep their minutes, and what is
/// stored stays as it is.
@Suite("One 15-minute unit: placement")
@MainActor
struct QuarterHourPlacementTests {
    private typealias Journey = PersonalMVPJourney

    @Test("A plan made at 13:07 starts its first block at 13:15")
    func aPlanStartsAtTheNextQuarterHour() async throws {
        // 13:00–14:20 holds an hour from 13:15 only; from 13:07 it held 13:07–14:07 and 13:20–14:20.
        let journey = try await Self.journey(
            now: Journey.date(day: 2, hour: 13, minute: 7),
            leavingFree: [Journey.monday: [(13 * 60, 14 * 60 + 20)]]
        )
        defer { journey.close() }
        let area = try await journey.area("학업")
        let report = try await journey.workItem(
            "보고서", minutes: 60, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 2)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.scheduleCandidates.map(\.interval.start).min() == Journey.date(day: 2, hour: 13, minute: 15))
        #expect(proposal.scheduleCandidates.filter { $0.workItemID == Self.work(report) }.map(\.interval)
            == [try Self.interval(day: 2, 13 * 60 + 15, 14 * 60 + 15)])
    }

    @Test("A block after a fixed event that ends at 10:10 starts at 10:15")
    func afterAnEventThatEndsOffTheQuarterHour() async throws {
        // 10:10–11:20 holds an hour from 10:15 only; before it held 10:10–11:10 and 10:20–11:20.
        let journey = try await Self.journey(
            now: Journey.date(day: 2, hour: 8),
            leavingFree: [Journey.monday: [(9 * 60, 11 * 60 + 20)]]
        )
        defer { journey.close() }
        try await journey.fixedBlock(
            "수업", from: Journey.date(day: 2, hour: 9), to: Journey.date(day: 2, hour: 10, minute: 10)
        )
        let area = try await journey.area("학업")
        let report = try await journey.workItem(
            "보고서", minutes: 60, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 2)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.scheduleCandidates.filter { $0.workItemID == Self.work(report) }.map(\.interval)
            == [try Self.interval(day: 2, 10 * 60 + 15, 11 * 60 + 15)])
    }

    @Test("A moved block starts on a quarter hour: an occurrence a new event displaces moves to 10:15")
    func aMoveStartsOnAQuarterHour() async throws {
        let journey = try await Self.journey(
            now: Journey.date(day: 2, hour: 8),
            leavingFree: [Journey.monday: [(9 * 60, 11 * 60 + 20)]]
        )
        defer { journey.close() }
        let area = try await journey.area("취미")
        let knitting = try await journey.routine("뜨개질", area: area, minutes: 60, occurrencesPerWeek: 1)
        let block = try journey.approvedOccurrence(of: knitting, at: Journey.date(day: 2, hour: 9), minutes: 60)
        try await journey.fixedBlock(
            "새 약속", from: Journey.date(day: 2, hour: 9), to: Journey.date(day: 2, hour: 10, minute: 10)
        )

        let proposal = try #require(await journey.primaryProposal())

        let move = try #require(proposal.existingBlockChanges.first { $0.blockID == block })
        #expect(move.after == (try Self.interval(day: 2, 10 * 60 + 15, 11 * 60 + 15)))
    }

    @Test("Task pieces start on quarter hours, and their lengths stay multiples of 15 minutes")
    func piecesStartOnQuarterHours() async throws {
        // No stretch holds two hours. Each starts and ends off the quarter hours, so every layout of
        // pieces started off them before (09:10, 09:20, or 09:35).
        let journey = try await Self.journey(
            now: Journey.date(day: 2, hour: 8),
            leavingFree: [
                Journey.monday: [(9 * 60 + 10, 10 * 60 + 5)],
                Journey.tuesday: [(9 * 60 + 5, 10 * 60 + 10)],
                Journey.wednesday: [(9 * 60 + 20, 10 * 60 + 35)],
            ]
        )
        defer { journey.close() }
        let area = try await journey.area("학업")
        let report = try await journey.workItem(
            "보고서", minutes: 120, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 4)
        )

        let proposal = try #require(await journey.primaryProposal())

        let pieces = proposal.scheduleCandidates.filter { $0.workItemID == Self.work(report) }.map(\.interval)
        #expect(pieces.count >= 2)
        #expect(pieces.reduce(0) { $0 + $1.durationMinutes } == 120)
        #expect(pieces.allSatisfy { $0.durationMinutes >= 30 && $0.durationMinutes % 15 == 0 })
        #expect(pieces.allSatisfy { Self.isOnQuarterHour($0.start) }, "\(pieces.map(Self.stamp))")
    }

    @Test("A stored 20-minute routine keeps its 20 minutes and starts on a quarter hour")
    func anOffQuarterLengthKeepsItsMinutes() async throws {
        // Tuesday 13:10–13:40 holds 20 minutes from 13:15 only; before it held 13:10 and 13:20.
        let journey = try await Self.journey(
            now: Journey.date(day: 2, hour: 8),
            leavingFree: [
                Journey.monday: [(9 * 60, 9 * 60 + 25)],
                Journey.tuesday: [(13 * 60 + 10, 13 * 60 + 40)],
            ]
        )
        defer { journey.close() }
        let area = try await journey.area("건강")
        let stretching = try await journey.routine("스트레칭", area: area, minutes: 20, occurrencesPerWeek: 2)

        let proposal = try #require(await journey.primaryProposal())

        let occurrences = proposal.scheduleCandidates
            .filter { $0.commitmentID == journey.commitmentID(of: stretching) }
            .map(\.interval)
            .sorted { $0.start < $1.start }
        #expect(occurrences == [
            try Self.interval(day: 2, 9 * 60, 9 * 60 + 20),
            try Self.interval(day: 3, 13 * 60 + 15, 13 * 60 + 35),
        ])
    }

    @Test("A day counts for a routine only when its length fits from a quarter hour")
    func aDayNeedsTheLengthFromAQuarterHour() async throws {
        // Monday 09:10–09:55 is 45 minutes, but from 09:15 it holds 40, so 운동 of 45 minutes has one
        // day, Tuesday, and the plan says the other has no day.
        let journey = try await Self.journey(
            now: Journey.date(day: 2, hour: 8),
            leavingFree: [
                Journey.monday: [(9 * 60 + 10, 9 * 60 + 55)],
                Journey.tuesday: [(9 * 60, 9 * 60 + 50)],
            ]
        )
        defer { journey.close() }
        let area = try await journey.area("건강")
        let exercise = try await journey.routine("운동", area: area, minutes: 45, occurrencesPerWeek: 2)

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.scheduleCandidates.filter { $0.commitmentID == journey.commitmentID(of: exercise) }
            .map(\.interval) == [try Self.interval(day: 3, 9 * 60, 9 * 60 + 45)])
        let shortfall = try #require(try await journey.command().attention.first { $0.id == "routine-day-shortfall" })
        #expect(shortfall.detail == "운동 1회는 넣을 날이 없어요. 루틴은 하루에 한 번, 한 회 시간 그대로만 잡을 수 있어요.")
    }

    @Test("A stored block at 13:08 stays where it is, and the plan around it is valid")
    func aStoredOffQuarterBlockStays() async throws {
        let journey = try await Self.journey(
            now: Journey.date(day: 2, hour: 8),
            leavingFree: [
                Journey.monday: [(9 * 60, 10 * 60)],
                Journey.tuesday: [(13 * 60, 15 * 60)],
            ]
        )
        defer { journey.close() }
        let area = try await journey.area("취미")
        let knitting = try await journey.routine("뜨개질", area: area, minutes: 30, occurrencesPerWeek: 1)
        let block = try journey.approvedOccurrence(
            of: knitting, at: Journey.date(day: 3, hour: 13, minute: 8), minutes: 30
        )
        let report = try await journey.workItem(
            "보고서", minutes: 60, area: area, at: Self.yesterday(journey), deadline: journey.dueOn(day: 3)
        )

        let proposal = try #require(await journey.primaryProposal())

        #expect(proposal.validation == .valid)
        #expect(!proposal.existingBlockChanges.contains { $0.blockID == block })
        #expect(!proposal.existingBlockCancellations.contains { $0.blockID == block })
        #expect(proposal.scheduleCandidates.contains { $0.workItemID == Self.work(report) })
        #expect(proposal.scheduleCandidates.allSatisfy { Self.isOnQuarterHour($0.interval.start) })
        let stored = try await journey.persistence.planningOwner.fetchBlock(id: block)
        #expect(stored.plannedStart == Journey.date(day: 3, hour: 13, minute: 8))
        #expect(stored.plannedEnd == Journey.date(day: 3, hour: 13, minute: 38))
    }

    @Test("시간 잡기 at 13:07 places its block at 13:15")
    func aRequestStartsAtTheNextQuarterHour() async throws {
        let calendar = Phase6BTestSupport.calendar()
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 11, day: 26, hour: 13, minute: 7)))
        let fixture = try WorkItemRequestTestFixture(now: now)
        // 13:00–14:20 holds an hour from 13:15 only; before, from 13:08 and 13:20.
        let period = fixture.period(start: now.addingTimeInterval(-7 * 60), end: now.addingTimeInterval(73 * 60))

        let proposal = try await fixture.proposal(durationMinutes: 60, period: period)

        #expect(proposal.scheduleCandidates.count == 1)
        let candidate = try #require(proposal.scheduleCandidates.first)
        #expect(candidate.interval.start == now.addingTimeInterval(8 * 60))
        #expect(candidate.interval.durationMinutes == 60)
    }

    @Test("Every proposed start is on a quarter hour in a busy week planned at 07:07, with events that end at :10")
    func aBusyWeekStartsOnQuarterHours() async throws {
        // A smaller week of `WeeklyPlanScaleTests`' shape (that test keeps the size), planned at 07:07,
        // with a morning class to 09:10, evenings from 18:10, weekend plans to 19:10, and routines and
        // tasks of 20 and 50 minutes among them.
        let journey = try await Journey.open(now: Journey.date(day: 2, hour: 7, minute: 7))
        defer { journey.close() }
        try await journey.typicalWeek()
        try await journey.flexibleProtectionEveryDay(startMinute: 12 * 60, windowMinutes: 120, requiredMinutes: 60)
        let weekdays = try RecurringWeekdaySet(bitmask: 0b011_1110)
        try await journey.recurring(
            "아침 수업", kind: .fixedCommitment, weekdays: weekdays, startMinute: 8 * 60, durationMinutes: 70
        )
        try await journey.recurring(
            "저녁 일정", kind: .fixedCommitment, weekdays: weekdays,
            startMinute: 18 * 60 + 10, durationMinutes: 2 * 60 + 50
        )
        try await journey.recurring(
            "주말 일정", kind: .fixedCommitment, weekdays: try RecurringWeekdaySet(bitmask: 0b100_0001),
            startMinute: 13 * 60, durationMinutes: 6 * 60 + 10
        )
        let area = try await journey.area("생활")
        var lengths: [UUID: Int] = [:]
        for index in 0 ..< 10 {
            let minutes = [20, 30, 45, 50, 60][index % 5]
            let routine = try await journey.routine(
                "루틴 \(index)", area: area, minutes: minutes,
                occurrencesPerWeek: 1 + index % 3, pace: index % 4 == 0 ? .frontline : .maintenance
            )
            lengths[routine] = minutes
        }
        for projectIndex in 0 ..< 3 {
            let project = try await journey.project(
                "프로젝트 \(projectIndex)", area: area,
                classification: projectIndex % 3 == 0 ? .focus : .maintenance
            )
            for taskIndex in 0 ..< 4 {
                _ = try await journey.task(
                    "할 일 \(projectIndex)-\(taskIndex)",
                    minutes: [30, 45, 50, 60, 90][(projectIndex + taskIndex) % 5],
                    project: project,
                    deadline: journey.dueOn(day: 4 + (projectIndex + taskIndex) % 5)
                )
            }
        }
        for index in 0 ..< 3 {
            try await journey.workItem(
                "따로 할 일 \(index)", minutes: index % 2 == 0 ? 60 : 50, area: area,
                at: Self.yesterday(journey), deadline: journey.dueOn(day: 5 + index % 4)
            )
        }

        let clock = ContinuousClock()
        let started = clock.now
        let outcome = try await journey.dataSource.plan(journey.request)
        let elapsed = clock.now - started
        print("QUARTER-HOUR-BUSY-WEEK elapsed=\(elapsed)")

        guard case .proposals(let set) = outcome else {
            Issue.record("Expected proposals, got \(outcome)")
            return
        }
        let proposals = [set.primary].compactMap { $0 } + set.alternatives
        #expect(!proposals.isEmpty)
        for proposal in proposals {
            #expect(!proposal.scheduleCandidates.isEmpty)
            let starts = proposal.scheduleCandidates.map(\.interval.start)
                + proposal.existingBlockChanges.map(\.after.start)
            let off = starts.filter { !Self.isOnQuarterHour($0) }
            #expect(off.isEmpty, "off the quarter hours: \(off.map(Self.stamp))")
            for (routine, minutes) in lengths {
                let placed = proposal.scheduleCandidates.filter { $0.commitmentID == journey.commitmentID(of: routine) }
                #expect(placed.allSatisfy { $0.interval.durationMinutes == minutes })
            }
        }
        #expect(elapsed < .seconds(20), "planning took \(elapsed)")
    }

    // MARK: - Helpers

    /// The journey at `now`, with only `windows` free in the week (minutes from midnight, by calendar
    /// weekday).
    private static func journey(
        now: Date,
        leavingFree windows: [Int: [(start: Int, end: Int)]]
    ) async throws -> Journey {
        let journey = try await Journey.open(now: now)
        for weekday in 1 ... 7 {
            try await journey.leaveFree(weekday: weekday, windows[weekday] ?? [])
        }
        return journey
    }

    private static func yesterday(_ journey: Journey) -> Date {
        journey.now.addingTimeInterval(-86_400)
    }

    private static func work(_ id: UUID) -> WorkItemID {
        WorkItemID(rawValue: "work-item:\(id.uuidString.lowercased())")
    }

    private static func interval(day: Int, _ start: Int, _ end: Int) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: Journey.date(day: day, hour: 0).addingTimeInterval(Double(start * 60)),
            end: Journey.date(day: day, hour: 0).addingTimeInterval(Double(end * 60))
        )
    }

    /// :00, :15, :30, or :45 on the journey's clock, with no seconds.
    nonisolated static func isOnQuarterHour(_ date: Date) -> Bool {
        let parts = Journey.calendar.dateComponents([.minute, .second, .nanosecond], from: date)
        return (parts.minute ?? 1) % 15 == 0 && parts.second == 0 && parts.nanosecond == 0
    }

    nonisolated static func stamp(_ interval: PlanningTimeInterval) -> String {
        "\(stamp(interval.start))–\(stamp(interval.end))"
    }

    nonisolated static func stamp(_ date: Date) -> String {
        let parts = Journey.calendar.dateComponents([.day, .hour, .minute], from: date)
        return String(format: "%d일 %02d:%02d", parts.day ?? 0, parts.hour ?? 0, parts.minute ?? 0)
    }
}

/// The places placement offers (step 1 S12): each starts on a quarter hour, from the first one in a
/// free stretch or, at the other end, from the last one it still fits after.
@Suite("One 15-minute unit: the places placement offers")
struct QuarterHourPlacesTests {
    private func stretch(_ start: Int, _ end: Int) throws -> PlanningTimeInterval {
        try PlanningTimeInterval(
            start: PersonalMVPJourney.date(day: 2, hour: 0).addingTimeInterval(Double(start * 60)),
            end: PersonalMVPJourney.date(day: 2, hour: 0).addingTimeInterval(Double(end * 60))
        )
    }

    @Test("Whole places start on a stretch's first quarter hour, or on the last one they still fit after")
    func wholePlaces() throws {
        let stretches = [try stretch(9 * 60 + 10, 10 * 60 + 50), try stretch(13 * 60 + 5, 14 * 60)]
        #expect(try PlacementPackingGenerator.atomic(durationMinutes: 30, windows: stretches).map { $0[0] } == [
            try stretch(9 * 60 + 15, 9 * 60 + 45), try stretch(10 * 60 + 15, 10 * 60 + 45),
            try stretch(13 * 60 + 15, 13 * 60 + 45), try stretch(13 * 60 + 30, 14 * 60),
        ])
        // A stored length off the quarter hours keeps its minutes, and still starts on one.
        #expect(try PlacementPackingGenerator.atomic(durationMinutes: 20, windows: stretches).map { $0[0] } == [
            try stretch(9 * 60 + 15, 9 * 60 + 35), try stretch(10 * 60 + 30, 10 * 60 + 50),
            try stretch(13 * 60 + 15, 13 * 60 + 35), try stretch(13 * 60 + 30, 13 * 60 + 50),
        ])
        // 13:05–14:00 holds 50 minutes only from 13:05, so it offers none now.
        #expect(try PlacementPackingGenerator.atomic(durationMinutes: 50, windows: stretches).map { $0[0] } == [
            try stretch(9 * 60 + 15, 10 * 60 + 5), try stretch(10 * 60, 10 * 60 + 50),
        ])
    }

    @Test("Pieces and split places start on quarter hours, inside their stretches")
    func piecesAndSplits() throws {
        let stretches = [try stretch(9 * 60 + 10, 10 * 60 + 50), try stretch(13 * 60 + 5, 14 * 60)]
        let pieces = try PlacementPackingGenerator.pieces(totalMinutes: 120, windows: stretches)
        #expect(!pieces.isEmpty)
        for packing in pieces {
            #expect(packing.reduce(0) { $0 + $1.durationMinutes } == 120)
            #expect(packing.allSatisfy { $0.durationMinutes >= 30 && $0.durationMinutes % 15 == 0 })
        }
        let splits = try PlacementPackingGenerator.divisible(
            totalMinutes: 90, minimumChunkMinutes: 30, windows: stretches
        ) + PlacementPackingGenerator.divisible(totalMinutes: 50, minimumChunkMinutes: 1, windows: stretches)
        #expect(!splits.isEmpty)
        for packing in pieces + splits {
            #expect(packing.allSatisfy { QuarterHourPlacementTests.isOnQuarterHour($0.start) },
                    "\(packing.map(QuarterHourPlacementTests.stamp))")
            #expect(packing.allSatisfy { piece in
                stretches.contains { $0.start <= piece.start && piece.end <= $0.end }
            })
        }
    }
}

/// The choices a user picks a time or a length from (step 1 S12): quarter hours, with a value already
/// stored off them offered once more where it falls, so it shows and saves unchanged.
@Suite("One 15-minute unit: the choices")
@MainActor
struct QuarterHourChoiceTests {
    @Test("Estimate choices are multiples of 15 minutes, every quarter hour from 15 minutes to 4 hours")
    func estimateChoicesAreQuarterHours() {
        let choices = WorkItemEstimateChoices.standard
        #expect(choices.allSatisfy { $0 % 15 == 0 })
        #expect(choices == Array(stride(from: 15, through: 240, by: 15)))
    }

    @Test("A stored estimate off the quarter hours, such as 50 minutes, stays as one more choice")
    func anOffQuarterEstimateStays() {
        let choices = WorkItemEstimateChoices.lengths(including: 50)
        #expect(choices == (WorkItemEstimateChoices.standard + [50]).sorted())
        #expect(choices.filter { $0 % 15 != 0 } == [50])
    }

    @Test("Routine length choices are multiples of 15 minutes: 한 회 steps a quarter hour, and + 루틴's wheel offers quarter hours")
    func routineLengthChoicesAreQuarterHours() {
        var draft = RoutineEditorDraft(normalMinutes: 30)
        draft.stepLength(up: true)
        #expect(draft.normalMinutes == 45)
        draft.stepLength(up: false)
        draft.stepLength(up: false)
        #expect(draft.normalMinutes == 15)
        #expect(QuarterHourChoices.minutes() == [0, 15, 30, 45])
    }

    @Test("A stored 20-minute routine opens and saves as 20, and steps to the nearest quarter hour that way")
    func anOffQuarterRoutineLength() async throws {
        var up = RoutineEditorDraft(normalMinutes: 20)
        up.stepLength(up: true)
        #expect(up.normalMinutes == 30)
        var down = RoutineEditorDraft(normalMinutes: 20)
        down.stepLength(up: false)
        #expect(down.normalMinutes == 15)
        var least = RoutineEditorDraft(normalMinutes: 0)
        least.stepLength(up: false)
        #expect(least.normalMinutes == 0)
        var most = RoutineEditorDraft(normalMinutes: 24 * 60)
        most.stepLength(up: true)
        #expect(most.normalMinutes == 24 * 60)

        // A routine stored at 20 minutes, as one made before the unit: its editor opens at 20, and a
        // save that does not touch the length keeps it.
        let persistence = try PersistenceController.preview()
        let context = persistence.container.mainContext
        let area = try LifeAreaInvariantTestSupport.insertActiveArea(in: context)
        let made = try await RoutineService(context: context, owner: persistence.planningOwner).createRoutine(
            title: "스트레칭", paceState: .maintenance, normalMinutes: 20,
            reducedMinutes: 20, minimumMinutes: 20, targetOccurrencesPerWeek: 3, lifeArea: area
        )
        let viewModel = RoutineListViewModel(context: context, owner: persistence.planningOwner)
        let routine = try #require(viewModel.activeRoutines.first { $0.id == made.id })
        var opened = viewModel.draft(for: routine)
        #expect(opened.normalMinutes == 20)
        opened.notes = "아침에"
        #expect(await viewModel.updateRoutine(routine, from: opened))
        #expect(viewModel.activeRoutines.first { $0.id == made.id }?.normalMinutes == 20)
    }

    @Test("Clock and length wheels offer the quarter hours, and a stored minute off them once more")
    func wheelMinutes() {
        #expect(QuarterHourChoices.minutes() == [0, 15, 30, 45])
        #expect(QuarterHourChoices.minutes(keeping: [8]) == [0, 8, 15, 30, 45])
        #expect(QuarterHourChoices.minutes(keeping: [30]) == [0, 15, 30, 45])
        #expect(QuarterHourChoices.minutes(keeping: [8, 50, 8]) == [0, 8, 15, 30, 45, 50])
        // A stored length of 50 minutes, or of 1시간 20분, keeps its minutes on the wheel.
        #expect(QuarterHourChoices.minutes(keeping: [50 % 60]) == [0, 15, 30, 45, 50])
        #expect(QuarterHourChoices.minutes(keeping: [80 % 60]) == [0, 15, 20, 30, 45])
    }

    @Test("Stepping goes to the nearest quarter hour that way: 20 to 30 up and to 15 down")
    func stepping() {
        #expect(QuarterHourChoices.up(from: 20) == 30)
        #expect(QuarterHourChoices.down(from: 20) == 15)
        #expect(QuarterHourChoices.up(from: 30) == 45)
        #expect(QuarterHourChoices.down(from: 30) == 15)
        #expect(QuarterHourChoices.up(from: 0) == 15)
        #expect(QuarterHourChoices.down(from: 10) == 0)
    }
}
