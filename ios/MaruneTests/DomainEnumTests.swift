import Testing
@testable import Marune

struct DomainEnumTests {
    @Test("Unknown enum raw values fall back safely")
    func unknownRawValuesFallback() {
        let project = Project(title: "알 수 없는 상태")
        project.statusRaw = "future-project-state"
        project.paceStateRaw = "future-pace-state"

        let step = ProjectStep(title: "알 수 없는 단계")
        step.statusRaw = "future-step-state"

        let routine = Routine(
            title: "알 수 없는 페이스",
            normalMinutes: 30,
            reducedMinutes: 15,
            minimumMinutes: 5,
            targetOccurrencesPerWeek: 3
        )
        routine.paceStateRaw = "future-routine-pace"

        #expect(project.status == .planned)
        #expect(project.paceState == .maintenance)
        #expect(step.status == .notStarted)
        #expect(routine.paceState == .maintenance)
    }
}
