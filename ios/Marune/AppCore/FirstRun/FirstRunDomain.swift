import Foundation

enum FirstRunExperience: String, CaseIterable, Sendable {
    case managesWell
    case plansButBreak
    case actsAdHoc
    case unsure
}

enum FirstRunAcquisitionPath: String, Sendable {
    case calendar
    case manual
}

enum FirstRunDailyPatternShape: String, Sendable {
    case fixed
    case flexible
}

enum FirstRunCheckpoint: Int, Comparable, Sendable {
    case notStarted = 0
    case realityConfirmed = 1
    /// The last checkpoint saved before 시작하기 (step 1 S7).
    case lifeStructureConfirmed = 2
    /// Saved by builds before step 1 S7, after their goal chapter. A device may still hold it; it
    /// resumes at Ready, as `lifeStructureConfirmed` does.
    case planningDirectionConfirmed = 3
    case completed = 4

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

enum FirstRunChapter: String, CaseIterable, Sendable {
    case introduction
    case reflection
    case promise
    case acquisitionChoice
    case calendarPermission
    case calendarSources
    case representativeWeek
    case representativeWeekCheck
    case calendarEvents
    case calendarEventConfirmation
    case calendarEventRecurrenceEditor
    case sleepEditor
    case manualWake
    case manualSleep
    case weekendDifference
    case weekendSleep
    case fixedCommitmentPrompt
    case fixedCommitmentEditor
    case fixedCommitmentTravel
    case fixedCommitmentTravelEditor
    case dailyPatternPrompt
    case dailyPatternShape
    case dailyPatternEditor
    case realityReview
    case lifeArea
    case project
    case routine
    case lifeStructureReview
    /// The chosen calendars copied into Marune (DECISIONS 2026-12-01, rule 2).
    case calendarCopy
    case ready
}

struct FirstRunExistingArea: Equatable, Hashable, Sendable, Identifiable {
    let id: UUID
    let name: String
}

struct FirstRunExistingProject: Equatable, Hashable, Sendable, Identifiable {
    let id: UUID
    let title: String
    let lifeAreaID: UUID?
}

struct FirstRunExistingRoutine: Equatable, Hashable, Sendable, Identifiable {
    let id: UUID
    let title: String
    let lifeAreaID: UUID?
    let targetOccurrencesPerWeek: Int
    let normalMinutes: Int?
    let reducedMinutes: Int?
    let minimumMinutes: Int?
}

struct FirstRunKnownFacts: Equatable, Sendable {
    var recurringPatterns: [RecurringTimePatternValue]
    var areas: [FirstRunExistingArea]
    var projects: [FirstRunExistingProject]
    var routines: [FirstRunExistingRoutine]
    var hasScheduleReality: Bool
    var hasExecutionReality: Bool

    static let empty = FirstRunKnownFacts(
        recurringPatterns: [],
        areas: [],
        projects: [],
        routines: [],
        hasScheduleReality: false,
        hasExecutionReality: false
    )

    var hasSleepPattern: Bool {
        recurringPatterns.contains { $0.kind == .sleep }
    }

    var hasLifeStructure: Bool {
        !areas.isEmpty || !projects.isEmpty || !routines.isEmpty
    }
}

enum FirstRunCalendarRecurrence: Equatable, Sendable {
    case none
    case weekly(RecurringWeekdaySet)
    case unsupportedExplicit
}

struct FirstRunCalendarEvent: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let recurrence: FirstRunCalendarRecurrence
    let provenance: RecurringTimePatternProvenance
}

struct FirstRunAreaDraft: Equatable, Hashable, Sendable, Identifiable {
    let id: String
    let name: String
    let symbolName: String?
}

struct FirstRunProjectDraft: Equatable, Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let areaDraftID: String?
    let existingAreaID: UUID?
}

enum FirstRunRoutineTarget: Equatable, Hashable, Sendable {
    case desired(Int)
    case band(minimum: Int, desired: Int)

    var desired: Int {
        switch self {
        case .desired(let value), .band(_, let value): value
        }
    }

    var minimum: Int? {
        guard case .band(let minimum, _) = self else { return nil }
        return minimum
    }
}

struct FirstRunRoutineDraft: Equatable, Hashable, Sendable, Identifiable {
    let id: String
    let title: String
    let target: FirstRunRoutineTarget
    let areaDraftID: String?
    let existingAreaID: UUID?
}

struct FirstRunLifeStructureDraft: Equatable, Sendable {
    var areas: [FirstRunAreaDraft] = []
    var projects: [FirstRunProjectDraft] = []
    var routines: [FirstRunRoutineDraft] = []
}

struct FirstRunLifeStructureReceipt: Equatable, Sendable {
    let areaIDsByDraftID: [String: UUID]
    let projectIDsByDraftID: [String: UUID]
    let routineIDsByDraftID: [String: UUID]
    let insertedAreas: Int
    let insertedProjects: Int
    let insertedRoutines: Int
}

struct FirstRunRealityEditContext: Equatable, Sendable {
    let label: String
    let kind: RecurringTimePatternKind
}

enum FirstRunRealityEditorOrigin: Equatable, Sendable {
    case collection
    case realityReview
}

struct FirstRunDraft: Equatable, Sendable {
    var experience: FirstRunExperience?
    var acquisitionPath: FirstRunAcquisitionPath?
    var calendars: [CalendarDescriptor] = []
    var selectedCalendarIDs: Set<String> = []
    var representativeWeek: DateInterval?
    var calendarEvents: [FirstRunCalendarEvent] = []
    var selectedCalendarEventIDs: [String] = []
    var calendarEventReviewIndex = 0
    var wakeMinute: Int?
    var patternWrites: [RecurringTimePatternWriteValues] = []
    var pendingFixedCommitment: RecurringTimePatternWriteValues?
    var dailyPatternShape: FirstRunDailyPatternShape?
    var realityEdit: FirstRunRealityEditContext?
    var realityEditorOrigin: FirstRunRealityEditorOrigin?
    var lifeStructure = FirstRunLifeStructureDraft()
    var realityConfirmed = false
    var lifeStructureConfirmed = false
}

struct FirstRunCalendarSourceLoad: Equatable, Sendable {
    let calendars: [CalendarDescriptor]
    let selectedCalendarIDs: Set<String>
}

struct FirstRunConversationState: Equatable, Sendable {
    var chapter: FirstRunChapter
    var knownFacts: FirstRunKnownFacts
    var draft: FirstRunDraft
    var checkpoint: FirstRunCheckpoint
    var failureCode: String?

    var currentCalendarEvent: FirstRunCalendarEvent? {
        guard draft.calendarEventReviewIndex < draft.selectedCalendarEventIDs.count else {
            return nil
        }
        let id = draft.selectedCalendarEventIDs[draft.calendarEventReviewIndex]
        return draft.calendarEvents.first { $0.id == id }
    }
}

enum FirstRunInput: Equatable, Sendable {
    case chooseExperience(FirstRunExperience)
    case continueFromReflection
    case acceptPromise
    case chooseAcquisition(FirstRunAcquisitionPath)
    case requestCalendarPermission
    case calendarPermissionResolved(CalendarEventAuthorizationStatus)
    case calendarsLoaded(FirstRunCalendarSourceLoad)
    case confirmCalendarSources(Set<String>)
    case chooseRepresentativeWeek(DateInterval)
    case confirmRepresentativeWeek(Bool)
    case calendarEventsLoaded([FirstRunCalendarEvent])
    case chooseCalendarEvents([String])
    case editCurrentCalendarEventRecurrence
    case confirmCurrentCalendarEvent(RecurringTimePatternWriteValues?)
    case confirmSleep([RecurringTimePatternWriteValues])
    case setWake(minute: Int)
    case setWeekdaySleep(RecurringTimePatternWriteValues)
    case setWeekendSame(Bool)
    case setWeekendSleep(RecurringTimePatternWriteValues)
    case chooseAddFixedCommitment(Bool)
    case addFixedCommitments([RecurringTimePatternWriteValues])
    case prepareFixedCommitment(RecurringTimePatternWriteValues)
    case setFixedCommitmentTravelRequired(Bool)
    case setFixedCommitmentTravel(beforeMinutes: Int, afterMinutes: Int)
    case chooseAddDailyPattern(Bool)
    case chooseDailyPatternShape(FirstRunDailyPatternShape)
    case addDailyPattern(RecurringTimePatternWriteValues)
    case addDailyPatterns([RecurringTimePatternWriteValues])
    case confirmReality
    case realityCommitted(FirstRunKnownFacts)
    case editReality
    case editRealityPattern(label: String, kind: RecurringTimePatternKind)
    case cancelRealityPatternEdit
    case removeRealityPattern(label: String, kind: RecurringTimePatternKind)
    case openRealityEditor(RecurringTimePatternKind)
    case setAreas([FirstRunAreaDraft])
    case addProject(FirstRunProjectDraft)
    case finishProjects
    case setProject(FirstRunProjectDraft?)
    case addRoutine(FirstRunRoutineDraft)
    case finishRoutines
    case setRoutine(FirstRunRoutineDraft?)
    case confirmLifeStructure
    case lifeStructureCommitted(FirstRunLifeStructureReceipt, FirstRunKnownFacts)
    case editLifeStructure
    case updateLifeAreaDraft(FirstRunAreaDraft)
    case updateProjectDraft(FirstRunProjectDraft)
    case updateRoutineDraft(FirstRunRoutineDraft)
    case removeLifeAreaDraft(String)
    case removeProjectDraft(String)
    case removeRoutineDraft(String)
    /// The copy step ended, copied or skipped.
    case finishCalendarCopy
    case complete
    case effectFailed(String)
}

enum FirstRunEffect: Equatable, Sendable {
    case requestCalendarPermission
    case loadCalendars
    case loadCalendarEvents(calendarIDs: [String], week: DateInterval)
    case confirmReality(patterns: [RecurringTimePatternWriteValues])
    case confirmLifeStructure(FirstRunLifeStructureDraft)
    case saveCheckpoint(FirstRunCheckpoint)
    case complete
}

struct FirstRunTransition: Equatable, Sendable {
    let state: FirstRunConversationState
    let effects: [FirstRunEffect]
}

enum FirstRunDirectorError: Error, Equatable, Sendable {
    case illegalTransition(chapter: FirstRunChapter, input: String)
    case missingRequiredDraft(String)
    case invalidSelection
}

enum FirstRunAuthorityError: Error, Equatable, Sendable {
    case invalidLifeArea
    case invalidProject
    case invalidRoutine
}
