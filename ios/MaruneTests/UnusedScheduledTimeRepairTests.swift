import Foundation
import Testing
@testable import Marune

@Suite("Unused scheduled time repair")
struct UnusedScheduledTimeRepairTests {
    @Test("Unknown, completed, and partial without an exact duration offer no repair")
    func nonRepairableOutcomesOfferNothing() throws {
        let planned = try PlanningDuration(minutes: 120)

        #expect(UnusedScheduledTimeRepair.offer(
            plannedDuration: planned,
            confirmedOutcome: nil,
            confirmedDuration: nil
        ) == nil)
        #expect(UnusedScheduledTimeRepair.offer(
            plannedDuration: planned,
            confirmedOutcome: .completed,
            confirmedDuration: nil
        ) == nil)
        #expect(UnusedScheduledTimeRepair.offer(
            plannedDuration: planned,
            confirmedOutcome: .partial,
            confirmedDuration: nil
        ) == nil)
    }

    @Test("Not-done offers the full planned duration")
    func notDoneOffersFullPlannedDuration() throws {
        let planned = try PlanningDuration(minutes: 120)

        let offer = UnusedScheduledTimeRepair.offer(
            plannedDuration: planned,
            confirmedOutcome: .notDone,
            confirmedDuration: nil
        )

        #expect(offer?.minutes == 120)
    }

    @Test("Exact partial offers only positive unused scheduled time")
    func exactPartialSubtractsActualAndClampsAtZero() throws {
        let planned = try PlanningDuration(minutes: 120)

        let offer = UnusedScheduledTimeRepair.offer(
            plannedDuration: planned,
            confirmedOutcome: .partial,
            confirmedDuration: try PlanningDuration(minutes: 45)
        )
        let exhausted = UnusedScheduledTimeRepair.offer(
            plannedDuration: planned,
            confirmedOutcome: .partial,
            confirmedDuration: try PlanningDuration(minutes: 150)
        )

        #expect(offer?.minutes == 75)
        #expect(exhausted == nil)
    }

    @Test("A repair next to already scheduled time says it adds the full amount")
    func repairNoticeStatesAmountIsAddedOnTop() {
        let notice = PlanningInteractionExistingScheduleNotice.text(
            purpose: .repairUnusedScheduledTime(scheduledBlockID: UUID()),
            requestedAmount: "1시간 15분"
        )

        #expect(notice == "이미 잡힌 시간과 별개로 1시간 15분을 더 잡아요.")
    }

    @Test("An ordinary request keeps the existing-schedule notice")
    func ordinaryRequestKeepsExistingScheduleNotice() {
        let notice = PlanningInteractionExistingScheduleNotice.text(
            purpose: .general,
            requestedAmount: "1시간 15분"
        )

        #expect(notice == "기존 일정은 그대로 두고 새 시간을 잡아요.")
    }
}
