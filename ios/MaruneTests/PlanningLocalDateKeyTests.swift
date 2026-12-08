import Foundation
import Testing
@testable import Marune

@Suite("Phase 5D-3 Routine placement determinism and DST")
struct RoutinePlacementDeterminismAndDSTTests {
    @Test("The same instant produces timezone-specific local-date evidence")
    func timezoneSpecificDateEvidence() {
        let instant = PlanningTestSupport.date(year: 2026, month: 8, day: 12, hour: 1)
        let seoul = PlanningLocalDateKey(
            date: instant,
            calendar: PlanningTestSupport.calendar("Asia/Seoul")
        )
        let newYork = PlanningLocalDateKey(
            date: instant,
            calendar: PlanningTestSupport.calendar("America/New_York")
        )
        #expect(seoul != newYork)
        #expect(seoul.canonicalValue == "2026-08-12")
        #expect(newYork.canonicalValue == "2026-08-11")
    }
}
