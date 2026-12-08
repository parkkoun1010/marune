import Foundation

struct PlanningPolicyV1: Equatable, Sendable {
    static let version = "planning-policy-v1"
    static let approved = PlanningPolicyV1()

    let version: String
    let concreteHorizonLocalDays: Int
    let feasibilityLookaheadDays: Int
    let allowsProjectSplitting: Bool
    let allowsFlexibleResize: Bool
    let allowsAutomaticCancellation: Bool
    let automaticallyCreatesRecovery: Bool
    let includesDormantProjects: Bool
    let maximumRoutineOccurrencesPerLocalDay: Int

    init(
        version: String = Self.version,
        concreteHorizonLocalDays: Int = 4,
        feasibilityLookaheadDays: Int = 14,
        allowsProjectSplitting: Bool = false,
        allowsFlexibleResize: Bool = false,
        allowsAutomaticCancellation: Bool = false,
        automaticallyCreatesRecovery: Bool = false,
        includesDormantProjects: Bool = false,
        maximumRoutineOccurrencesPerLocalDay: Int = 1
    ) {
        self.version = version
        self.concreteHorizonLocalDays = concreteHorizonLocalDays
        self.feasibilityLookaheadDays = feasibilityLookaheadDays
        self.allowsProjectSplitting = allowsProjectSplitting
        self.allowsFlexibleResize = allowsFlexibleResize
        self.allowsAutomaticCancellation = allowsAutomaticCancellation
        self.automaticallyCreatesRecovery = automaticallyCreatesRecovery
        self.includesDormantProjects = includesDormantProjects
        self.maximumRoutineOccurrencesPerLocalDay = maximumRoutineOccurrencesPerLocalDay
    }
}
