import Foundation
import Testing
@testable import Marune

@Suite("Reflect periods with area time")
struct ReflectPeriodFinderTests {
    private let calendar = ReflectRealityFixture.calendar
    private let work = ReflectShareFixture.area(1, "일", order: 0)
    private let health = ReflectShareFixture.area(2, "건강", order: 1)
    private let archived = ReflectShareFixture.area(3, "옛 영역", order: 2, archived: true)

    /// Wednesday 2026-08-19 15:00. The current week starts on Monday 08-17, the current month on
    /// 08-01, the current quarter and half on 07-01, and the current year on 01-01.
    private var asOf: Date { ReflectRealityFixture.asOf }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 10) -> Date {
        calendar.date(from: DateComponents(
            timeZone: calendar.timeZone, year: year, month: month, day: day, hour: hour
        ))!
    }

    private func dated(
        _ area: ReviewLifeAreaMetadata?,
        at start: Date,
        minutes: Int = 60,
        kind: ScheduledBlockKind = .projectStepWork,
        planState: ScheduledPlanState = .planned,
        approval: ScheduleApprovalSource = .planningProposal
    ) -> Phase7FDatedAreaTimeBlock {
        Phase7FDatedAreaTimeBlock(
            block: AreaTimeBlock(
                blockID: UUID(), kind: kind, planState: planState, approvalSource: approval,
                lifeAreaID: area?.id, plannedMinutes: minutes, outcome: .unknown, observedMinutes: nil
            ),
            interval: DateInterval(start: start, end: start.addingTimeInterval(Double(minutes * 60)))
        )
    }

    private func periods(
        _ blocks: [Phase7FDatedAreaTimeBlock],
        asOf: Date? = nil
    ) -> [ReviewPeriodUnit: [Int]] {
        AreaTimePeriodFinder(calendar: calendar).periodsBack(
            in: Phase7FAreaTimeHistory(lifeAreas: [work, health, archived], blocks: blocks),
            asOf: asOf ?? self.asOf
        )
    }

    private func noPeriods() -> [ReviewPeriodUnit: [Int]] {
        Dictionary(uniqueKeysWithValues: ReviewPeriodUnit.allCases.map { ($0, [Int]()) })
    }

    @Test("a history with no blocks has no periods, and every unit still has an entry")
    func emptyHistory() {
        #expect(periods([]) == noPeriods())
    }

    @Test("a period with no area time is skipped, and the periods are nearest first")
    func emptyPeriodsAreSkipped() {
        // July 15 (this quarter and half), May 10 (last quarter and half), and November 20 of last year.
        let found = periods([
            dated(work, at: date(2026, 7, 15)),
            dated(health, at: date(2026, 5, 10)),
            dated(work, at: date(2025, 11, 20)),
            dated(work, at: date(2026, 7, 16)),
        ])
        // The weeks of 07-13, 05-04, and 2025-11-17 are 5, 15, and 39 weeks before the week of 08-17.
        #expect(found[.week] == [5, 15, 39])
        // June is empty, and November 2025 is nine months back.
        #expect(found[.month] == [1, 3, 9])
        // July is in the current quarter, so only the quarters of May and of November 2025 are earlier.
        #expect(found[.quarter] == [1, 3])
        #expect(found[.half] == [1, 2])
        // May is in the current year.
        #expect(found[.year] == [1])
    }

    @Test("calendar events, fixed time, and plans that were moved or cancelled are not area time")
    func blocksThatDoNotCountAreIgnored() {
        #expect(periods([
            dated(work, at: date(2026, 7, 12), kind: .appleFixed, approval: .calendarImport),
            dated(work, at: date(2026, 5, 5), approval: .calendarImport),
            dated(work, at: date(2026, 4, 29), kind: .sleep, approval: .directUser),
            dated(work, at: date(2026, 3, 22), kind: .maruneFixed, approval: .directUser),
            dated(work, at: date(2025, 12, 15), planState: .superseded),
            dated(work, at: date(2025, 8, 8), planState: .cancelled),
            dated(work, at: date(2025, 1, 1), kind: .flexibleWork),
        ]) == noPeriods())
    }

    @Test("a block with no area, an unknown area, or no minutes is not area time")
    func blocksWithoutAreaTimeAreIgnored() {
        let stray = ReflectShareFixture.area(99, "없는 영역", order: 9)
        #expect(periods([
            dated(nil, at: date(2026, 7, 12)),
            dated(stray, at: date(2026, 5, 5)),
            dated(work, at: date(2026, 3, 29), minutes: 0),
        ]) == noPeriods())
    }

    @Test("an archived area that has time makes its periods count")
    func archivedAreaCounts() {
        let found = periods([dated(archived, at: date(2026, 5, 5))])
        #expect(found[.month] == [3])
        #expect(found[.quarter] == [1])
        #expect(found[.half] == [1])
        #expect(found[.year] == [])
    }

    @Test("a block that crosses an edge belongs to both periods it overlaps")
    func blocksAcrossEdges() {
        // July 31 23:00 until August 1 01:00: July is last month and August is this one.
        let monthEdge = periods([dated(work, at: date(2026, 7, 31, 23), minutes: 120)])
        #expect(monthEdge[.month] == [1])
        // Both days are in the week of 07-27 and in this quarter.
        #expect(monthEdge[.week] == [3])
        #expect(monthEdge[.quarter] == [])

        // June 30 23:00 until July 1 01:00: June and July, the second and the third quarter, the first and the second half.
        let quarterEdge = periods([dated(work, at: date(2026, 6, 30, 23), minutes: 120)])
        #expect(quarterEdge[.month] == [1, 2])
        #expect(quarterEdge[.quarter] == [1])
        #expect(quarterEdge[.half] == [1])
        #expect(quarterEdge[.year] == [])

        // December 31 23:00 until January 1 01:00 touches two years.
        let yearEdge = periods([dated(work, at: date(2025, 12, 31, 23), minutes: 120)])
        #expect(yearEdge[.month] == [7, 8])
        #expect(yearEdge[.quarter] == [2, 3])
        #expect(yearEdge[.half] == [1, 2])
        #expect(yearEdge[.year] == [1])
    }

    @Test("a block that ends exactly at an edge stays in the period before it")
    func blocksEndingOnAnEdge() {
        // June 30 22:00 until July 1 00:00.
        let found = periods([dated(work, at: date(2026, 6, 30, 22), minutes: 120)])
        #expect(found[.month] == [2])
        #expect(found[.quarter] == [1])
        #expect(found[.half] == [1])
        // Sunday 08-16 22:00 until Monday 08-17 00:00 stays in the week before this one.
        #expect(periods([dated(work, at: date(2026, 8, 16, 22), minutes: 120)])[.week] == [1])
    }

    @Test("the current period is not an earlier period")
    func currentPeriodIsLeftOut() {
        // Wednesday 08-05 is in this month, quarter, half, and year, and two weeks before this one.
        let found = periods([dated(work, at: date(2026, 8, 5))])
        #expect(found[.week] == [2])
        #expect(found[.month] == [])
        #expect(found[.quarter] == [])
        #expect(found[.half] == [])
        #expect(found[.year] == [])
        // A block in the current week is in no earlier week.
        #expect(periods([dated(work, at: date(2026, 8, 18))])[.week] == [])
    }

    @Test("the result does not depend on the order of the blocks")
    func orderDoesNotMatter() {
        let blocks = [
            dated(work, at: date(2026, 7, 15)),
            dated(health, at: date(2026, 5, 10)),
            dated(archived, at: date(2025, 11, 20)),
            dated(work, at: date(2025, 2, 3)),
        ]
        #expect(periods(blocks) == periods(blocks.reversed()))
        #expect(periods(blocks)[.month] == [1, 3, 9, 18])
    }

    /// A small deterministic generator, so a failure can be run again.
    private struct Generator {
        var state: UInt64
        mutating func next(_ upperBound: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(upperBound))
        }
    }

    @Test("for every unit the periods found are the ones the resolver says a counted block overlaps")
    func findsExactlyTheOverlappedPeriods() throws {
        var generator = Generator(state: 2026_11_16)
        let origin = date(2024, 1, 1, 0)
        let lengths = [30, 60, 90, 480, 1_500, 3_000]
        var blocks: [Phase7FDatedAreaTimeBlock] = []
        for _ in 0..<1_500 {
            let start = origin.addingTimeInterval(Double(generator.next(960 * 86_400)))
            blocks.append(dated(work, at: start, minutes: lengths[generator.next(lengths.count)]))
        }
        // Blocks on the edges of weeks, months, quarters, halves, and years.
        blocks += [
            dated(work, at: date(2026, 6, 30, 23), minutes: 120),
            dated(work, at: date(2026, 6, 30, 22), minutes: 120),
            dated(work, at: date(2025, 12, 31, 23), minutes: 120),
            dated(work, at: date(2024, 12, 31, 23), minutes: 120),
            dated(work, at: date(2026, 3, 31, 23), minutes: 120),
            dated(work, at: date(2026, 8, 16, 23), minutes: 120),
        ]
        let found = periods(blocks)
        let resolver = ReviewPeriodResolver(calendar: calendar)
        for unit in ReviewPeriodUnit.allCases {
            var expected: [Int] = []
            for back in 1...min(400, unit.farthest) {
                let period = try resolver.resolve(ReviewPeriodSelection(unit: unit, periodsBack: back), asOf: asOf)
                if blocks.contains(where: { $0.interval.start < period.end && $0.interval.end > period.start }) {
                    expected.append(back)
                }
            }
            #expect(found[unit] == expected, "\(unit)")
            #expect(!expected.isEmpty, "\(unit) has periods in this data")
        }
    }

    @Test("the history is read up to the latest start among the current periods")
    func historyCutoff() {
        let resolver = ReviewPeriodResolver(calendar: calendar)
        // Wednesday 08-19: the week starts on 08-17, later than the month, so nothing changes for weeks.
        #expect(resolver.historyCutoff(asOf: date(2026, 8, 19, 15)) == date(2026, 8, 17, 0))
        #expect(resolver.historyCutoff(asOf: date(2026, 8, 26, 10)) == date(2026, 8, 24, 0))
        // Wednesday 12-02: the week started on 11-30, before the month, so the month decides.
        #expect(resolver.historyCutoff(asOf: date(2026, 12, 2, 10)) == date(2026, 12, 1, 0))
        // Saturday 2027-01-02: the new year is the latest start.
        #expect(resolver.historyCutoff(asOf: date(2027, 1, 2, 10)) == date(2027, 1, 1, 0))
        // At the start of the week itself.
        #expect(resolver.historyCutoff(asOf: date(2026, 8, 17, 0)) == date(2026, 8, 17, 0))
    }

    @Test("a block in the days of the week that belong to the month before still counts for that month")
    func weekThatStartsInThePreviousMonth() {
        // Wednesday 2026-09-02: the current week started on Monday 08-31. The only block is that Monday's,
        // so August has area time only through it, and it is read because the cutoff is 09-01.
        let asOf = date(2026, 9, 2, 10)
        let cutoff = ReviewPeriodResolver(calendar: calendar).historyCutoff(asOf: asOf)
        let block = dated(work, at: date(2026, 8, 31, 10))
        #expect(block.interval.start < cutoff)
        let found = periods([block], asOf: asOf)
        #expect(found[.month] == [1])
        #expect(found[.week] == [])
        #expect(found[.quarter] == [])
    }
}
