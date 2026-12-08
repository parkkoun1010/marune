import Foundation
import Testing
@testable import Marune

struct MaruneNowTimelineMarkerTests {
    private let support = TodayCommandTestSupport.self
    /// 11:15
    private var referenceNow: Date { support.date(hour: 11, minute: 15) }

    @Test("일정이 없으면 표시선도 없다")
    func noBlocksNoMarker() {
        #expect(index([]) == nil)
    }

    @Test("모두 아직 끝나지 않았으면 맨 앞에 온다")
    func allUpcomingPutsTheMarkerFirst() {
        #expect(index([end(12, 0), end(13, 30)]) == 0)
    }

    @Test("모두 끝났으면 맨 뒤에 온다")
    func allEndedPutsTheMarkerLast() {
        #expect(index([end(9, 0), end(10, 30)]) == 2)
        #expect(index([end(10, 59)]) == 1)
    }

    @Test("끝난 일정과 남은 일정 사이에 온다")
    func markerSitsBetweenEndedAndRemaining() {
        #expect(index([end(9, 0), end(10, 0), end(12, 0), end(13, 0)]) == 2)
        #expect(index([end(9, 0), end(12, 0)]) == 1)
    }

    @Test("진행 중인 일정은 끝나지 않은 것이라 표시선이 그 앞에 온다")
    func inProgressBlockCountsAsNotEnded() {
        // The second block runs 11:00-11:30, so it is in progress at 11:15.
        #expect(index([end(10, 0), end(11, 30), end(12, 0)]) == 1)
    }

    @Test("끝나는 시각이 지금과 같으면 끝난 것으로 센다")
    func blockEndingExactlyNowHasEnded() {
        #expect(index([end(11, 15)]) == 1)
        #expect(index([end(11, 15), end(12, 0)]) == 1)
        #expect(index([end(11, 16)]) == 0)
    }

    private func index(_ plannedEnds: [Date]) -> Int? {
        MaruneNowTimelineMarker.index(plannedEnds: plannedEnds, referenceNow: referenceNow)
    }

    private func end(_ hour: Int, _ minute: Int) -> Date {
        support.date(hour: hour, minute: minute)
    }
}

struct MaruneTodayOverlapTests {
    private let support = TodayCommandTestSupport.self
    /// 11:15
    private var referenceNow: Date { support.now }

    @Test("겹치는 일정은 한 묶음이 되고 맞닿기만 하면 따로다")
    func overlappingEntriesFormOneRun() {
        let entries = [
            entry(1, 9, 0, 60, .maruneFixed),
            entry(2, 9, 30, 60, .routineOccurrence),
            entry(3, 10, 30, 30, .maruneFixed),
            entry(4, 13, 0, 60, .maruneFixed),
        ]
        #expect(MaruneTodayFlowEntry.overlapRuns(in: entries) == [0..<2])
    }

    @Test("묶음의 겹친 시간은 둘 이상이 함께인 시간이다")
    func sharedMinutesCountTimeTwoOrMoreAreOn() {
        // 9-12, 10-11, 10:30-11:30: two or more run from 10:00 to 11:30.
        let entries = [
            entry(1, 9, 0, 180, .maruneFixed),
            entry(2, 10, 0, 60, .routineOccurrence),
            entry(3, 10, 30, 60, .maruneFixed),
        ]
        #expect(MaruneTodayFlowEntry.overlapRuns(in: entries) == [0..<3])
        #expect(MaruneTodayFlowEntry.sharedMinutes(in: 0..<3, of: entries) == 90)
    }

    @Test("아직 시작하지 않은 계획이 겹칠 때만 옮길 계획 보기를 준다")
    func onlyAPlanNotYetBegunOffersTheMove() {
        let ahead = [entry(1, 12, 0, 60, .maruneFixed), entry(2, 12, 30, 60, .routineOccurrence)]
        #expect(MaruneTodayFlowEntry.offersMove(0..<2, in: ahead, referenceNow: referenceNow))

        // At 11:15 the routine has begun, so Plan keeps it where it is.
        let begun = [entry(1, 11, 0, 60, .maruneFixed), entry(2, 11, 0, 60, .routineOccurrence)]
        #expect(!MaruneTodayFlowEntry.offersMove(0..<2, in: begun, referenceNow: referenceNow))

        let noPlan = [entry(1, 14, 0, 60, .maruneFixed), entry(2, 14, 30, 60, .maruneFixed)]
        #expect(!MaruneTodayFlowEntry.offersMove(0..<2, in: noPlan, referenceNow: referenceNow))
    }

    private func entry(
        _ suffix: Int,
        _ hour: Int,
        _ minute: Int,
        _ duration: Int,
        _ kind: ScheduledBlockKind
    ) -> MaruneTodayFlowEntry {
        let block = support.block(suffix: suffix, hour: hour, minute: minute, duration: duration, kind: kind)
        return MaruneTodayFlowEntry(kind: .block(ScheduleCalendarBlockPresentation(block: block, execution: nil)))
    }
}
