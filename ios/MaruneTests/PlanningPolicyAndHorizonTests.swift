import Foundation
import Testing
@testable import Marune

struct PlanningPolicyAndHorizonTests {
    @Test("Approved planning policy fixes Phase 5 v1 safety switches")
    func approvedPolicy() {
        let policy = PlanningPolicyV1.approved
        #expect(policy.version == "planning-policy-v1")
        #expect(policy.concreteHorizonLocalDays == 4)
        #expect(policy.feasibilityLookaheadDays == 14)
        #expect(!policy.allowsProjectSplitting)
        #expect(!policy.allowsFlexibleResize)
        #expect(!policy.allowsAutomaticCancellation)
        #expect(!policy.automaticallyCreatesRecovery)
        #expect(!policy.includesDormantProjects)
        #expect(policy.maximumRoutineOccurrencesPerLocalDay == 1)
    }

    @Test("Concrete horizon begins now and ends at local day start plus four days")
    func concreteMidday() throws {
        let calendar = PlanningTestSupport.calendar()
        let now = PlanningTestSupport.date(year: 2028, month: 1, day: 5, hour: 17)
        let horizon = try PlanningHorizonCalculator.calculate(referenceNow: now, calendar: calendar)
        #expect(horizon.concreteStart == now)
        #expect(horizon.concreteEnd == PlanningTestSupport.date(year: 2028, month: 1, day: 9))
    }

    @Test("Near-midnight request still includes remaining local day and next three days")
    func concreteNearMidnight() throws {
        let calendar = PlanningTestSupport.calendar()
        let now = PlanningTestSupport.date(
            year: 2028,
            month: 1,
            day: 5,
            hour: 23,
            minute: 59
        )
        let horizon = try PlanningHorizonCalculator.calculate(referenceNow: now, calendar: calendar)
        #expect(horizon.concreteEnd == PlanningTestSupport.date(year: 2028, month: 1, day: 9))
        #expect(horizon.concreteRange.contains(now))
        #expect(!horizon.concreteRange.contains(horizon.concreteEnd))
    }

    @Test("Seoul feasibility uses fourteen calendar dates")
    func seoulFeasibility() throws {
        let calendar = PlanningTestSupport.calendar("Asia/Seoul")
        let now = PlanningTestSupport.date(year: 2028, month: 2, day: 20, hour: 9)
        let horizon = try PlanningHorizonCalculator.calculate(referenceNow: now, calendar: calendar)
        #expect(horizon.feasibilityEnd == PlanningTestSupport.date(
            year: 2028,
            month: 3,
            day: 5,
            hour: 9
        ))
    }

    @Test("New York spring DST uses Calendar arithmetic instead of fixed seconds")
    func newYorkSpringDST() throws {
        let calendar = PlanningTestSupport.calendar("America/New_York")
        let now = PlanningTestSupport.date(
            year: 2028,
            month: 3,
            day: 11,
            hour: 12,
            timeZone: "America/New_York"
        )
        let horizon = try PlanningHorizonCalculator.calculate(referenceNow: now, calendar: calendar)
        #expect(horizon.concreteEnd == PlanningTestSupport.date(
            year: 2028,
            month: 3,
            day: 15,
            timeZone: "America/New_York"
        ))
        let dayStart = calendar.startOfDay(for: now)
        #expect(horizon.concreteEnd.timeIntervalSince(dayStart) == 95 * 3_600)
        #expect(horizon.feasibilityEnd == PlanningTestSupport.date(
            year: 2028,
            month: 3,
            day: 25,
            hour: 12,
            timeZone: "America/New_York"
        ))
    }

    @Test("New York fall DST uses Calendar arithmetic instead of fixed seconds")
    func newYorkFallDST() throws {
        let calendar = PlanningTestSupport.calendar("America/New_York")
        let now = PlanningTestSupport.date(
            year: 2028,
            month: 11,
            day: 4,
            hour: 12,
            timeZone: "America/New_York"
        )
        let horizon = try PlanningHorizonCalculator.calculate(referenceNow: now, calendar: calendar)
        let dayStart = calendar.startOfDay(for: now)
        #expect(horizon.concreteEnd.timeIntervalSince(dayStart) == 97 * 3_600)
        #expect(horizon.feasibilityEnd == PlanningTestSupport.date(
            year: 2028,
            month: 11,
            day: 18,
            hour: 12,
            timeZone: "America/New_York"
        ))
    }

    @Test("Invalid policy values fail with a typed horizon error")
    func invalidPolicy() {
        let policy = PlanningPolicyV1(concreteHorizonLocalDays: 0)
        #expect(throws: PlanningFoundationError.invalidPlanningHorizon) {
            try PlanningHorizonCalculator.calculate(
                referenceNow: PlanningTestSupport.referenceNow,
                calendar: PlanningTestSupport.calendar(),
                policy: policy
            )
        }
    }
}
