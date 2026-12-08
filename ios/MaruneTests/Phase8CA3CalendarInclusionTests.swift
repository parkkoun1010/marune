import Foundation
import Testing
@testable import Marune

@Suite("Phase 8C-A.3 persistent Calendar inclusion")
struct Phase8CA3CalendarInclusionTests {
    @Test("Calendar choice remains draft-only until Reality confirmation")
    func firstRunCalendarChoiceIsDraftOnly() throws {
        var director = FirstRunConversationDirector(state: calendarSourceState())
        let calendar = try descriptor(id: "selected")

        _ = try director.send(.calendarsLoaded(FirstRunCalendarSourceLoad(
            calendars: [calendar],
            selectedCalendarIDs: ["selected"]
        )))
        let selection = try director.send(.confirmCalendarSources(["selected"]))

        #expect(selection.state.draft.selectedCalendarIDs == ["selected"])
        #expect(selection.effects.isEmpty)
    }

    private func descriptor(id: String) throws -> CalendarDescriptor {
        try CalendarDescriptor(
            calendarIdentifier: id,
            title: id,
            sourceIdentifier: "source",
            sourceTitle: "source",
            sourceTypeRaw: "local",
            calendarTypeRaw: "local",
            allowsContentModifications: true,
            isImmutable: false,
            isSubscribed: false,
            isBirthdayCalendar: false
        )
    }

    private func calendarSourceState() -> FirstRunConversationState {
        FirstRunConversationState(
            chapter: .calendarSources,
            knownFacts: .empty,
            draft: FirstRunDraft(acquisitionPath: .calendar),
            checkpoint: .notStarted,
            failureCode: nil
        )
    }
}
