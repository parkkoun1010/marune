import Foundation

struct FirstRunConversationDirector: Sendable {
    private(set) var state: FirstRunConversationState

    init(state: FirstRunConversationState) {
        self.state = state
    }

    init(
        knownFacts: FirstRunKnownFacts = .empty,
        checkpoint: FirstRunCheckpoint = .notStarted
    ) {
        let chapter: FirstRunChapter
        switch checkpoint {
        case .notStarted:
            chapter = .introduction
        case .realityConfirmed:
            chapter = knownFacts.hasLifeStructure ? .lifeStructureReview : .lifeArea
        case .lifeStructureConfirmed, .planningDirectionConfirmed, .completed:
            // Ready follows the life structure (step 1 S7), so a device that stopped at or inside
            // the goal chapter of an older build opens there too. A direction it had begun was
            // never stored and is gone.
            chapter = .ready
        }
        state = FirstRunConversationState(
            chapter: chapter,
            knownFacts: knownFacts,
            draft: FirstRunDraft(
                realityConfirmed: checkpoint >= .realityConfirmed,
                lifeStructureConfirmed: checkpoint >= .lifeStructureConfirmed
            ),
            checkpoint: checkpoint,
            failureCode: nil
        )
    }

    mutating func send(_ input: FirstRunInput) throws -> FirstRunTransition {
        state.failureCode = nil
        var effects: [FirstRunEffect] = []

        switch (state.chapter, input) {
        case (.introduction, .chooseExperience(let experience)):
            state.draft.experience = experience
            state.chapter = .reflection

        case (.reflection, .continueFromReflection):
            state.chapter = .promise

        case (.promise, .acceptPromise):
            state.chapter = .acquisitionChoice

        case (.acquisitionChoice, .chooseAcquisition(let path)):
            state.draft.acquisitionPath = path
            state.chapter = path == .calendar ? .calendarPermission : manualEntryChapter()

        case (.calendarPermission, .requestCalendarPermission):
            effects = [.requestCalendarPermission]

        case (.calendarPermission, .calendarPermissionResolved(let status)):
            if status == .fullAccess {
                state.chapter = .calendarSources
                effects = [.loadCalendars]
            } else {
                state.draft.acquisitionPath = .manual
                state.chapter = manualEntryChapter()
            }

        case (.calendarSources, .calendarsLoaded(let load)):
            state.draft.calendars = CalendarDescriptor.stableSorted(load.calendars)
            let available = Set(state.draft.calendars.map(\.calendarIdentifier))
            state.draft.selectedCalendarIDs = load.selectedCalendarIDs.intersection(available)

        case (.calendarSources, .confirmCalendarSources(let ids)):
            let available = Set(state.draft.calendars.map(\.calendarIdentifier))
            guard !ids.isEmpty, ids.isSubset(of: available) else {
                throw FirstRunDirectorError.invalidSelection
            }
            state.draft.selectedCalendarIDs = ids
            state.chapter = .representativeWeek

        case (.representativeWeek, .chooseRepresentativeWeek(let interval)):
            guard interval.start < interval.end else {
                throw FirstRunDirectorError.invalidSelection
            }
            state.draft.representativeWeek = interval
            state.chapter = .representativeWeekCheck

        case (.representativeWeekCheck, .confirmRepresentativeWeek(false)):
            state.draft.representativeWeek = nil
            state.chapter = .representativeWeek

        case (.representativeWeekCheck, .confirmRepresentativeWeek(true)):
            guard let week = state.draft.representativeWeek,
                  !state.draft.selectedCalendarIDs.isEmpty else {
                throw FirstRunDirectorError.missingRequiredDraft("representativeWeek")
            }
            state.chapter = .calendarEvents
            effects = [.loadCalendarEvents(
                calendarIDs: state.draft.selectedCalendarIDs.sorted(),
                week: week
            )]

        case (.calendarEvents, .calendarEventsLoaded(let events)):
            state.draft.calendarEvents = events.sorted(by: Self.calendarEventOrder)

        case (.calendarEvents, .chooseCalendarEvents(let ids)):
            let selectable = Set(state.draft.calendarEvents.filter { !$0.isAllDay }.map(\.id))
            guard Set(ids).isSubset(of: selectable) else {
                throw FirstRunDirectorError.invalidSelection
            }
            state.draft.selectedCalendarEventIDs = Array(Set(ids)).sorted()
            state.draft.calendarEventReviewIndex = 0
            state.chapter = ids.isEmpty ? manualEntryChapter() : .calendarEventConfirmation

        case (.calendarEventConfirmation, .editCurrentCalendarEventRecurrence):
            guard let event = state.currentCalendarEvent,
                  event.recurrence == .none,
                  !event.isAllDay else {
                throw FirstRunDirectorError.invalidSelection
            }
            state.chapter = .calendarEventRecurrenceEditor

        case (.calendarEventConfirmation, .confirmCurrentCalendarEvent(let pattern)):
            guard state.currentCalendarEvent != nil else {
                throw FirstRunDirectorError.missingRequiredDraft("calendarEvent")
            }
            if let pattern {
                Self.appendUniquePatterns([pattern], to: &state.draft.patternWrites)
            }
            state.draft.calendarEventReviewIndex += 1
            if state.draft.calendarEventReviewIndex >= state.draft.selectedCalendarEventIDs.count {
                state.chapter = manualEntryChapter()
            }

        case (.calendarEventRecurrenceEditor, .confirmCurrentCalendarEvent(let pattern)):
            guard let event = state.currentCalendarEvent,
                  event.recurrence == .none,
                  let pattern,
                  pattern.origin == .calendarConfirmed else {
                throw FirstRunDirectorError.invalidSelection
            }
            Self.appendUniquePatterns([pattern], to: &state.draft.patternWrites)
            state.draft.calendarEventReviewIndex += 1
            state.chapter = state.draft.calendarEventReviewIndex
                >= state.draft.selectedCalendarEventIDs.count
                ? manualEntryChapter()
                : .calendarEventConfirmation

        case (.sleepEditor, .confirmSleep(let patterns)):
            guard !patterns.isEmpty,
                  patterns.allSatisfy({ $0.kind == .sleep }),
                  Self.hasExactWeekCoverage(patterns) else {
                throw FirstRunDirectorError.invalidSelection
            }
            if Self.replaceRealityEdit(with: patterns, in: &state.draft) {
                state.draft.realityEditorOrigin = nil
                state.chapter = .realityReview
            } else {
                state.draft.patternWrites.removeAll { $0.kind == .sleep }
                Self.appendUniquePatterns(patterns, to: &state.draft.patternWrites)
                state.draft.realityEditorOrigin = nil
                state.chapter = .fixedCommitmentPrompt
            }

        case (.manualWake, .setWake(let minute)):
            guard (0 ..< 1_440).contains(minute) else {
                throw FirstRunDirectorError.invalidSelection
            }
            state.draft.wakeMinute = minute
            state.chapter = .manualSleep

        case (.manualSleep, .setWeekdaySleep(let pattern)):
            guard pattern.kind == .sleep else {
                throw FirstRunDirectorError.invalidSelection
            }
            Self.appendUniquePatterns([pattern], to: &state.draft.patternWrites)
            state.chapter = .weekendDifference

        case (.weekendDifference, .setWeekendSame(true)):
            guard let index = state.draft.patternWrites.lastIndex(where: { $0.kind == .sleep }) else {
                throw FirstRunDirectorError.missingRequiredDraft("weekdaySleep")
            }
            state.draft.patternWrites[index] = try state.draft.patternWrites[index]
                .replacingWeekdays(RecurringWeekdaySet(bitmask: 0x7f))
            state.chapter = .fixedCommitmentPrompt

        case (.weekendDifference, .setWeekendSame(false)):
            state.chapter = .weekendSleep

        case (.weekendSleep, .setWeekendSleep(let pattern)):
            guard pattern.kind == .sleep else {
                throw FirstRunDirectorError.invalidSelection
            }
            Self.appendUniquePatterns([pattern], to: &state.draft.patternWrites)
            state.chapter = .fixedCommitmentPrompt

        case (.fixedCommitmentPrompt, .chooseAddFixedCommitment(true)):
            state.draft.pendingFixedCommitment = nil
            state.draft.realityEdit = nil
            state.draft.realityEditorOrigin = .collection
            state.chapter = .fixedCommitmentEditor

        case (.fixedCommitmentPrompt, .chooseAddFixedCommitment(false)):
            state.chapter = .dailyPatternPrompt

        case (.fixedCommitmentEditor, .addFixedCommitments(let patterns)):
            guard !patterns.isEmpty,
                  patterns.allSatisfy({ $0.kind == .fixedCommitment }) else {
                throw FirstRunDirectorError.invalidSelection
            }
            let completedEdit = Self.replaceRealityEdit(with: patterns, in: &state.draft)
            if !completedEdit {
                Self.appendUniquePatterns(patterns, to: &state.draft.patternWrites)
            }
            state.draft.pendingFixedCommitment = nil
            state.draft.realityEditorOrigin = nil
            state.chapter = completedEdit ? .realityReview : .fixedCommitmentPrompt

        case (.fixedCommitmentEditor, .prepareFixedCommitment(let pattern)):
            guard pattern.kind == .fixedCommitment else {
                throw FirstRunDirectorError.invalidSelection
            }
            state.draft.pendingFixedCommitment = pattern
            state.chapter = .fixedCommitmentTravel

        case (.fixedCommitmentTravel, .setFixedCommitmentTravelRequired(false)):
            guard let pattern = state.draft.pendingFixedCommitment else {
                throw FirstRunDirectorError.missingRequiredDraft("fixedCommitment")
            }
            let completedEdit = Self.replaceRealityEdit(with: [pattern], in: &state.draft)
            if !completedEdit {
                Self.appendUniquePatterns([pattern], to: &state.draft.patternWrites)
            }
            state.draft.pendingFixedCommitment = nil
            state.draft.realityEditorOrigin = nil
            state.chapter = completedEdit ? .realityReview : .fixedCommitmentPrompt

        case (.fixedCommitmentTravel, .setFixedCommitmentTravelRequired(true)):
            guard state.draft.pendingFixedCommitment != nil else {
                throw FirstRunDirectorError.missingRequiredDraft("fixedCommitment")
            }
            state.chapter = .fixedCommitmentTravelEditor

        case (.fixedCommitmentTravelEditor, .setFixedCommitmentTravel(let before, let after)):
            guard before >= 0, after >= 0, (before > 0 || after > 0),
                  let pattern = state.draft.pendingFixedCommitment else {
                throw FirstRunDirectorError.invalidSelection
            }
            let updated = try pattern.replacingTravel(
                beforeMinutes: before,
                afterMinutes: after
            )
            let completedEdit = Self.replaceRealityEdit(with: [updated], in: &state.draft)
            if !completedEdit {
                Self.appendUniquePatterns([updated], to: &state.draft.patternWrites)
            }
            state.draft.pendingFixedCommitment = nil
            state.draft.realityEditorOrigin = nil
            state.chapter = completedEdit ? .realityReview : .fixedCommitmentPrompt

        case (.dailyPatternPrompt, .chooseAddDailyPattern(true)):
            state.draft.realityEdit = nil
            state.draft.realityEditorOrigin = .collection
            state.chapter = .dailyPatternShape

        case (.dailyPatternPrompt, .chooseAddDailyPattern(false)):
            state.chapter = .realityReview

        case (.dailyPatternShape, .chooseDailyPatternShape(let shape)):
            state.draft.dailyPatternShape = shape
            state.chapter = .dailyPatternEditor

        case (.dailyPatternEditor, .addDailyPattern(let pattern)):
            guard pattern.kind != .sleep, pattern.kind != .fixedCommitment else {
                throw FirstRunDirectorError.invalidSelection
            }
            if state.draft.realityEdit == nil {
                switch (state.draft.dailyPatternShape, pattern.timeShape) {
                case (.fixed, .fixed), (.flexible, .flexibleProtected): break
                default: throw FirstRunDirectorError.invalidSelection
                }
            }
            let completedEdit = Self.replaceRealityEdit(with: [pattern], in: &state.draft)
            if !completedEdit {
                Self.appendUniquePatterns([pattern], to: &state.draft.patternWrites)
            }
            state.draft.dailyPatternShape = nil
            state.draft.realityEditorOrigin = nil
            state.chapter = completedEdit ? .realityReview : .dailyPatternPrompt

        case (.dailyPatternEditor, .addDailyPatterns(let patterns)):
            guard !patterns.isEmpty,
                  patterns.allSatisfy({ $0.kind != .sleep && $0.kind != .fixedCommitment }) else {
                throw FirstRunDirectorError.invalidSelection
            }
            let completedEdit = Self.replaceRealityEdit(with: patterns, in: &state.draft)
            if !completedEdit {
                Self.appendUniquePatterns(patterns, to: &state.draft.patternWrites)
            }
            state.draft.dailyPatternShape = nil
            state.draft.realityEditorOrigin = nil
            state.chapter = completedEdit ? .realityReview : .dailyPatternPrompt

        case (.realityReview, .confirmReality):
            if state.draft.patternWrites.isEmpty {
                state.draft.realityConfirmed = true
                state.checkpoint = max(state.checkpoint, .realityConfirmed)
                state.chapter = state.knownFacts.hasLifeStructure
                    ? .lifeStructureReview : .lifeArea
                effects = [.saveCheckpoint(.realityConfirmed)]
            } else {
                effects = [.confirmReality(patterns: state.draft.patternWrites)]
            }

        case (.realityReview, .editReality):
            state.chapter = .fixedCommitmentPrompt

        case (.realityReview, .editRealityPattern(let label, let kind)):
            state.draft.realityEdit = FirstRunRealityEditContext(label: label, kind: kind)
            state.draft.realityEditorOrigin = .realityReview
            switch kind {
            case .sleep: state.chapter = .sleepEditor
            case .fixedCommitment: state.chapter = .fixedCommitmentEditor
            default:
                state.draft.dailyPatternShape = nil
                state.chapter = .dailyPatternEditor
            }

        case (.realityReview, .removeRealityPattern(let label, let kind)):
            let normalizedLabel = Self.normalized(label)
            state.draft.patternWrites.removeAll {
                $0.kind == kind && Self.normalized($0.label) == normalizedLabel
            }

        case (.realityReview, .openRealityEditor(let kind)):
            state.draft.realityEdit = nil
            state.draft.realityEditorOrigin = .realityReview
            switch kind {
            case .sleep: state.chapter = .sleepEditor
            case .fixedCommitment: state.chapter = .fixedCommitmentEditor
            default:
                state.draft.dailyPatternShape = nil
                state.chapter = .dailyPatternEditor
            }

        case (.sleepEditor, .cancelRealityPatternEdit),
             (.fixedCommitmentEditor, .cancelRealityPatternEdit),
             (.fixedCommitmentTravel, .cancelRealityPatternEdit),
             (.fixedCommitmentTravelEditor, .cancelRealityPatternEdit),
             (.dailyPatternShape, .cancelRealityPatternEdit),
             (.dailyPatternEditor, .cancelRealityPatternEdit):
            let returnChapter: FirstRunChapter
            if state.draft.realityEditorOrigin == .realityReview
                || state.draft.realityEdit != nil {
                returnChapter = .realityReview
            } else {
                switch state.chapter {
                case .fixedCommitmentEditor, .fixedCommitmentTravel,
                     .fixedCommitmentTravelEditor:
                    returnChapter = .fixedCommitmentPrompt
                case .dailyPatternShape, .dailyPatternEditor:
                    returnChapter = .dailyPatternPrompt
                case .sleepEditor:
                    throw FirstRunDirectorError.invalidSelection
                default:
                    throw FirstRunDirectorError.invalidSelection
                }
            }
            state.draft.realityEdit = nil
            state.draft.realityEditorOrigin = nil
            state.draft.pendingFixedCommitment = nil
            state.draft.dailyPatternShape = nil
            state.chapter = returnChapter

        case (.realityReview, .realityCommitted(let facts)):
            state.knownFacts = facts
            state.draft.patternWrites = []
            state.draft.realityConfirmed = true
            state.checkpoint = max(state.checkpoint, .realityConfirmed)
            state.chapter = facts.hasLifeStructure ? .lifeStructureReview : .lifeArea
            effects = [.saveCheckpoint(.realityConfirmed)]

        case (.lifeArea, .setAreas(let areas)):
            state.draft.lifeStructure.areas = Self.uniqueAreas(areas)
            state.chapter = .project

        case (.project, .addProject(let project)):
            guard !project.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FirstRunDirectorError.invalidSelection
            }
            if let index = state.draft.lifeStructure.projects.firstIndex(where: {
                $0.id == project.id || Self.sameProjectSemantics($0, project)
            }) {
                state.draft.lifeStructure.projects[index] = project
            } else {
                state.draft.lifeStructure.projects.append(project)
            }

        case (.project, .finishProjects):
            state.chapter = .routine

        case (.project, .setProject(let project)):
            state.draft.lifeStructure.projects = project.map { [$0] } ?? []
            state.chapter = .routine

        case (.routine, .addRoutine(let routine)):
            guard !routine.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (1 ... 7).contains(routine.target.desired),
                  (routine.target.minimum ?? 1) <= routine.target.desired else {
                throw FirstRunDirectorError.invalidSelection
            }
            if let index = state.draft.lifeStructure.routines.firstIndex(where: {
                $0.id == routine.id || Self.sameRoutineSemantics($0, routine)
            }) {
                state.draft.lifeStructure.routines[index] = routine
            } else {
                state.draft.lifeStructure.routines.append(routine)
            }

        case (.routine, .finishRoutines):
            state.chapter = .lifeStructureReview

        case (.routine, .setRoutine(let routine)):
            state.draft.lifeStructure.routines = routine.map { [$0] } ?? []
            state.chapter = .lifeStructureReview

        case (.lifeStructureReview, .confirmLifeStructure):
            if state.draft.lifeStructure == FirstRunLifeStructureDraft() {
                state.draft.lifeStructureConfirmed = true
                state.checkpoint = max(state.checkpoint, .lifeStructureConfirmed)
                state.chapter = chapterAfterLifeStructure()
                effects = [.saveCheckpoint(.lifeStructureConfirmed)]
            } else {
                effects = [.confirmLifeStructure(state.draft.lifeStructure)]
            }

        case (.lifeStructureReview, .editLifeStructure):
            state.chapter = .lifeArea

        case (.lifeStructureReview, .updateLifeAreaDraft(let area)):
            guard !area.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FirstRunDirectorError.invalidSelection
            }
            guard !state.draft.lifeStructure.areas.contains(where: {
                $0.id != area.id && Self.normalized($0.name) == Self.normalized(area.name)
            }) else {
                throw FirstRunDirectorError.invalidSelection
            }
            if let index = state.draft.lifeStructure.areas.firstIndex(where: {
                $0.id == area.id
            }) {
                state.draft.lifeStructure.areas[index] = area
            } else {
                state.draft.lifeStructure.areas.append(area)
            }

        case (.lifeStructureReview, .updateProjectDraft(let project)):
            guard !project.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw FirstRunDirectorError.invalidSelection
            }
            guard !state.draft.lifeStructure.projects.contains(where: {
                $0.id != project.id && Self.sameProjectSemantics($0, project)
            }) else {
                throw FirstRunDirectorError.invalidSelection
            }
            if let index = state.draft.lifeStructure.projects.firstIndex(where: {
                $0.id == project.id
            }) {
                state.draft.lifeStructure.projects[index] = project
            } else {
                state.draft.lifeStructure.projects.append(project)
            }

        case (.lifeStructureReview, .updateRoutineDraft(let routine)):
            guard !routine.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (1 ... 7).contains(routine.target.desired),
                  (routine.target.minimum ?? 1) <= routine.target.desired else {
                throw FirstRunDirectorError.invalidSelection
            }
            guard !state.draft.lifeStructure.routines.contains(where: {
                $0.id != routine.id && Self.sameRoutineSemantics($0, routine)
            }) else {
                throw FirstRunDirectorError.invalidSelection
            }
            if let index = state.draft.lifeStructure.routines.firstIndex(where: {
                $0.id == routine.id
            }) {
                state.draft.lifeStructure.routines[index] = routine
            } else {
                state.draft.lifeStructure.routines.append(routine)
            }

        case (.lifeStructureReview, .removeLifeAreaDraft(let id)):
            state.draft.lifeStructure.areas.removeAll { $0.id == id }
            state.draft.lifeStructure.projects.removeAll { $0.areaDraftID == id }
            state.draft.lifeStructure.routines.removeAll { $0.areaDraftID == id }

        case (.lifeStructureReview, .removeProjectDraft(let id)):
            state.draft.lifeStructure.projects.removeAll { $0.id == id }

        case (.lifeStructureReview, .removeRoutineDraft(let id)):
            state.draft.lifeStructure.routines.removeAll { $0.id == id }

        case (.lifeStructureReview, .lifeStructureCommitted(_, let facts)):
            // A routine's 최소 was stored with it, in the same write (step 1 S7).
            state.knownFacts = facts
            state.draft.lifeStructureConfirmed = true
            state.checkpoint = max(state.checkpoint, .lifeStructureConfirmed)
            state.chapter = chapterAfterLifeStructure()
            effects = [.saveCheckpoint(.lifeStructureConfirmed)]

        case (.calendarCopy, .finishCalendarCopy):
            state.chapter = .ready

        case (.ready, .complete):
            effects = [.complete]

        case (_, .effectFailed(let code)):
            state.failureCode = code

        default:
            throw FirstRunDirectorError.illegalTransition(
                chapter: state.chapter,
                input: Self.inputName(input)
            )
        }

        return FirstRunTransition(state: state, effects: effects)
    }

    private func manualEntryChapter() -> FirstRunChapter {
        let hasSleep = state.knownFacts.hasSleepPattern
            || state.draft.patternWrites.contains { $0.kind == .sleep }
        return hasSleep ? .fixedCommitmentPrompt : .sleepEditor
    }

    /// The copy of the chosen calendars follows the life structure, whose 카테고리 it files the
    /// events under, and the 보호 일정 saved before it (DECISIONS 2026-12-01, rules 2 and 3). With no
    /// 카테고리 it could copy nothing, so Ready follows.
    private func chapterAfterLifeStructure() -> FirstRunChapter {
        state.draft.acquisitionPath == .calendar
            && !state.draft.selectedCalendarIDs.isEmpty
            && !state.knownFacts.areas.isEmpty
            ? .calendarCopy : .ready
    }

    /// Every day is a shown day of exactly one sleep. Each sleep is shown on the days it starts
    /// (`RecurringTimePatternDaySemantics`), so two sleeps may share a stored weekday and still
    /// cover different days.
    private static func hasExactWeekCoverage(
        _ patterns: [RecurringTimePatternWriteValues]
    ) -> Bool {
        var mask = 0
        for pattern in patterns {
            let shown = RecurringTimePatternDaySemantics.sleepShownDays(
                ofStored: pattern.weekdays,
                shape: pattern.timeShape
            ).bitmask
            guard mask & shown == 0 else { return false }
            mask |= shown
        }
        return mask == 0x7f
    }

    private static func sameProjectSemantics(
        _ lhs: FirstRunProjectDraft,
        _ rhs: FirstRunProjectDraft
    ) -> Bool {
        normalized(lhs.title) == normalized(rhs.title)
            && lhs.areaDraftID == rhs.areaDraftID
            && lhs.existingAreaID == rhs.existingAreaID
    }

    private static func sameRoutineSemantics(
        _ lhs: FirstRunRoutineDraft,
        _ rhs: FirstRunRoutineDraft
    ) -> Bool {
        normalized(lhs.title) == normalized(rhs.title)
            && lhs.areaDraftID == rhs.areaDraftID
            && lhs.existingAreaID == rhs.existingAreaID
    }

    private static func normalized(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func appendUniquePatterns(
        _ candidates: [RecurringTimePatternWriteValues],
        to values: inout [RecurringTimePatternWriteValues]
    ) {
        for candidate in candidates where !values.contains(where: {
            samePatternSemantics($0, candidate)
        }) {
            values.append(candidate)
        }
    }

    @discardableResult
    private static func replaceRealityEdit(
        with candidates: [RecurringTimePatternWriteValues],
        in draft: inout FirstRunDraft
    ) -> Bool {
        guard let edit = draft.realityEdit else { return false }
        let normalizedLabel = normalized(edit.label)
        draft.patternWrites.removeAll {
            $0.kind == edit.kind && normalized($0.label) == normalizedLabel
        }
        appendUniquePatterns(candidates, to: &draft.patternWrites)
        draft.realityEdit = nil
        return true
    }

    private static func samePatternSemantics(
        _ lhs: RecurringTimePatternWriteValues,
        _ rhs: RecurringTimePatternWriteValues
    ) -> Bool {
        normalized(lhs.label) == normalized(rhs.label)
            && lhs.kind == rhs.kind
            && lhs.weekdays == rhs.weekdays
            && lhs.timeShape == rhs.timeShape
            && lhs.treatment == rhs.treatment
            && lhs.activeStartDateKey == rhs.activeStartDateKey
            && lhs.activeEndDateKey == rhs.activeEndDateKey
            && lhs.travelBeforeMinutes == rhs.travelBeforeMinutes
            && lhs.travelAfterMinutes == rhs.travelAfterMinutes
            && lhs.origin == rhs.origin
            && lhs.provenance == rhs.provenance
    }

    private static func uniqueAreas(_ values: [FirstRunAreaDraft]) -> [FirstRunAreaDraft] {
        var names = Set<String>()
        return values.filter {
            names.insert($0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
                .inserted
        }
    }

    private static func calendarEventOrder(
        _ lhs: FirstRunCalendarEvent,
        _ rhs: FirstRunCalendarEvent
    ) -> Bool {
        if lhs.start != rhs.start { return lhs.start < rhs.start }
        if lhs.end != rhs.end { return lhs.end < rhs.end }
        return lhs.id < rhs.id
    }

    private static func inputName(_ input: FirstRunInput) -> String {
        String(describing: input).split(separator: "(", maxSplits: 1).first.map(String.init)
            ?? "unknown"
    }
}

private extension RecurringTimePatternWriteValues {
    func replacingWeekdays(_ weekdays: RecurringWeekdaySet) throws -> Self {
        try Self(
            label: label,
            kind: kind,
            weekdays: weekdays,
            timeShape: timeShape,
            treatment: treatment,
            activeStartDateKey: activeStartDateKey,
            activeEndDateKey: activeEndDateKey,
            travelBeforeMinutes: travelBeforeMinutes,
            travelAfterMinutes: travelAfterMinutes,
            origin: origin,
            provenance: provenance
        ).validated()
    }

    func validated() throws -> Self {
        _ = try value(id: UUID(), createdAt: .distantPast, updatedAt: .distantPast)
        return self
    }

    func replacingTravel(beforeMinutes: Int, afterMinutes: Int) throws -> Self {
        try Self(
            label: label,
            kind: kind,
            weekdays: weekdays,
            timeShape: timeShape,
            treatment: treatment,
            activeStartDateKey: activeStartDateKey,
            activeEndDateKey: activeEndDateKey,
            travelBeforeMinutes: beforeMinutes,
            travelAfterMinutes: afterMinutes,
            origin: origin,
            provenance: provenance
        ).validated()
    }
}
