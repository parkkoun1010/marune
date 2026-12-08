import Foundation

struct PlanningHorizon: Equatable, Sendable {
    let concreteStart: Date
    let concreteEnd: Date
    let feasibilityEnd: Date

    var concreteRange: Range<Date> { concreteStart..<concreteEnd }
    var feasibilityRange: Range<Date> { concreteStart..<feasibilityEnd }
}

enum PlanningHorizonCalculator {
    static func calculate(
        referenceNow: Date,
        calendar: Calendar,
        policy: PlanningPolicyV1 = .approved
    ) throws -> PlanningHorizon {
        guard referenceNow.timeIntervalSinceReferenceDate.isFinite,
              policy.concreteHorizonLocalDays > 0,
              policy.feasibilityLookaheadDays >= policy.concreteHorizonLocalDays else {
            throw PlanningFoundationError.invalidPlanningHorizon
        }
        let dayStart = calendar.startOfDay(for: referenceNow)
        guard let concreteEnd = calendar.date(
            byAdding: .day,
            value: policy.concreteHorizonLocalDays,
            to: dayStart
        ), let feasibilityEnd = calendar.date(
            byAdding: .day,
            value: policy.feasibilityLookaheadDays,
            to: referenceNow
        ), referenceNow < concreteEnd, concreteEnd <= feasibilityEnd else {
            throw PlanningFoundationError.invalidPlanningHorizon
        }
        return PlanningHorizon(
            concreteStart: referenceNow,
            concreteEnd: concreteEnd,
            feasibilityEnd: feasibilityEnd
        )
    }
}
