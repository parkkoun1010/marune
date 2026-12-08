#if DEBUG
import SwiftData
import SwiftUI

enum DirectAddFixture {
    @MainActor
    static func makeView() -> some View {
        let persistence = try! PersistenceController.preview()
        let context = persistence.container.mainContext
        let isTightWeek = ProcessInfo.processInfo.arguments.contains("-directAddTightWeekUITestFixture")
        let referenceNow = isTightWeek ? tightWeekDate() : fixtureDate()
        let usesConflictClarificationFixture = ProcessInfo.processInfo.arguments.contains(
            "-directAddRealityConflictClarificationUITestFixture"
        )
        let usesRealityConflictFixture = usesConflictClarificationFixture
            || ProcessInfo.processInfo.arguments.contains(
                "-directAddRealityConflictUITestFixture"
            )
        let usesLifeFrameConflictFixture = ProcessInfo.processInfo.arguments.contains(
            "-directAddLifeFrameConflictUITestFixture"
        )
        // Each 카테고리 has the preset of its place, as a new 카테고리 gets (2026-11-21).
        let creative = LifeArea(
            name: "창작",
            sortOrder: 0,
            symbolName: "paintpalette",
            createdAt: referenceNow,
            colorHex: LifeAreaColor.presets[0].hex
        )
        let health = LifeArea(
            name: "건강",
            sortOrder: 1,
            symbolName: "heart",
            createdAt: referenceNow,
            colorHex: LifeAreaColor.presets[1].hex
        )
        let project = Project(
            title: "앨범 데모 완성",
            status: .active,
            paceState: .frontline,
            lifeArea: creative,
            createdAt: referenceNow
        )
        let routine = usesRealityConflictFixture ? nil : Routine(
            title: "달리기",
            paceState: .maintenance,
            normalMinutes: nil,
            reducedMinutes: nil,
            minimumMinutes: nil,
            targetOccurrencesPerWeek: 3,
            lifeArea: health,
            createdAt: referenceNow
        )
        let task = WorkItem(
            title: "소개 글 교정",
            standaloneLifeArea: creative,
            createdAt: referenceNow
        )
        context.insert(creative)
        context.insert(health)
        context.insert(project)
        if let routine {
            context.insert(routine)
        }
        context.insert(task)
        // A 세부 카테고리 of 창작 for the pickers of + › 프로젝트 and + › 할 일 (2026-11-18).
        if ProcessInfo.processInfo.arguments.contains("-directAddSubcategoryUITestFixture") {
            context.insert(ActivityCategory(name: "작곡", lifeArea: creative, createdAt: referenceNow))
        }
        // A 보류 project and a 완료 project, for the project pickers of + (2026-11-21).
        if ProcessInfo.processInfo.arguments.contains("-directAddProjectClassificationUITestFixture") {
            let onHold = Project(
                title: "보류 프로젝트", status: .paused, paceState: .maintenance, sortOrder: 1,
                lifeArea: creative, createdAt: referenceNow
            )
            let done = Project(
                title: "완료 프로젝트", status: .completed, paceState: .maintenance, sortOrder: 2,
                lifeArea: creative, createdAt: referenceNow
            )
            context.insert(onHold)
            context.insert(done)
            // A 할 일 of each, so the list of existing items can be checked the same way.
            context.insert(WorkItem(title: "보류 프로젝트의 할 일", project: onHold, createdAt: referenceNow))
            context.insert(WorkItem(title: "완료 프로젝트의 할 일", project: done, createdAt: referenceNow))
        }
        // 소개 글 교정 placed directly at 11:00–11:24, so its time can be changed
        // from the block detail (2026-11-11). With -directAddOffQuarterTimeChangeUITestFixture it is
        // at 13:08–13:32, a time stored off the quarter hours (step 1 S12).
        if ProcessInfo.processInfo.arguments.contains("-directAddTimeChangeUITestFixture") {
            let offQuarter = ProcessInfo.processInfo.arguments.contains(
                "-directAddOffQuarterTimeChangeUITestFixture"
            )
            let start = referenceNow.addingTimeInterval(offQuarter ? 4 * 3_600 + 8 * 60 : 2 * 3_600)
            let block = ScheduledBlock(
                title: task.title,
                kind: .projectStepWork,
                planState: .planned,
                constraint: .hard,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .directUser,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(24 * 60),
                estimatedMinutes: 24,
                timeZoneIdentifier: "Asia/Seoul",
                isUserLocked: true,
                blocksPlanning: true,
                approvedAt: referenceNow,
                lifeArea: creative,
                createdAt: referenceNow,
                updatedAt: referenceNow
            )
            let workBlock = ProjectWorkBlock(
                projectIDSnapshot: nil,
                projectStepIDSnapshot: task.id,
                projectTitleSnapshot: nil,
                stepTitleSnapshot: task.title,
                estimatedMinutesSnapshot: 24,
                projectStep: task,
                scheduledBlock: block,
                createdAt: referenceNow
            )
            context.insert(block)
            context.insert(workBlock)
        }
        // Step 2 S3: two Marune plans the user moved, so they are pinned (자료 조사, a 할 일 at 12:00–13:00,
        // and 스트레칭, a 루틴 at 13:30–14:00), and one nobody moved (발표 연습, a 할 일 at 14:30–15:30).
        // The tasks were typed in two days before, so neither reads as an 일정.
        if ProcessInfo.processInfo.arguments.contains("-directAddPinnedPlanUITestFixture") {
            let typedIn = referenceNow.addingTimeInterval(-2 * 86_400)
            let planned = referenceNow.addingTimeInterval(-86_400)
            let stretching = Routine(
                title: "스트레칭",
                paceState: .maintenance,
                normalMinutes: 30,
                reducedMinutes: 30,
                minimumMinutes: 30,
                targetOccurrencesPerWeek: 3,
                lifeArea: health,
                createdAt: typedIn
            )
            context.insert(stretching)
            func plan(
                _ title: String,
                kind: ScheduledBlockKind,
                at hours: Double,
                minutes: Int,
                pinned: Bool,
                lifeArea: LifeArea
            ) -> ScheduledBlock {
                let start = referenceNow.addingTimeInterval(hours * 3_600)
                let block = ScheduledBlock(
                    title: title,
                    kind: kind,
                    planState: .planned,
                    constraint: .flexible,
                    timeSemantics: .absolute,
                    availability: .busy,
                    approvalSource: .planningProposal,
                    plannedStart: start,
                    plannedEnd: start.addingTimeInterval(Double(minutes * 60)),
                    estimatedMinutes: minutes,
                    timeZoneIdentifier: "Asia/Seoul",
                    isUserLocked: pinned,
                    blocksPlanning: true,
                    approvedAt: planned,
                    lifeArea: lifeArea,
                    createdAt: planned,
                    updatedAt: planned
                )
                context.insert(block)
                return block
            }
            for (title, hours, pinned) in [("자료 조사", 3.0, true), ("발표 연습", 5.5, false)] {
                let item = WorkItem(title: title, standaloneLifeArea: creative, createdAt: typedIn)
                context.insert(item)
                let block = plan(
                    title, kind: .projectStepWork, at: hours, minutes: 60, pinned: pinned, lifeArea: creative
                )
                context.insert(ProjectWorkBlock(
                    projectIDSnapshot: nil,
                    projectStepIDSnapshot: item.id,
                    projectTitleSnapshot: nil,
                    stepTitleSnapshot: title,
                    estimatedMinutesSnapshot: 60,
                    projectStep: item,
                    scheduledBlock: block,
                    createdAt: planned
                ))
            }
            let occurrence = plan(
                stretching.title, kind: .routineOccurrence, at: 4.5, minutes: 30, pinned: true, lifeArea: health
            )
            context.insert(RoutineOccurrence(
                routineIDSnapshot: stretching.id,
                titleSnapshot: stretching.title,
                plannedMinutesSnapshot: 30,
                routine: stretching,
                scheduledBlock: occurrence,
                createdAt: planned
            ))
            // Two plans whose 카테고리 앨범 데모 완성 decides (2026-11-27): its 할 일 믹스 다듬기 at
            // 09:30–10:30, and its routine 독서 연습 at 10:30–11:00.
            let mixing = WorkItem(title: "믹스 다듬기", project: project, createdAt: typedIn)
            context.insert(mixing)
            context.insert(ProjectWorkBlock(
                projectIDSnapshot: project.id,
                projectStepIDSnapshot: mixing.id,
                projectTitleSnapshot: project.title,
                stepTitleSnapshot: mixing.title,
                estimatedMinutesSnapshot: 60,
                projectStep: mixing,
                scheduledBlock: plan(
                    mixing.title, kind: .projectStepWork, at: 0.5, minutes: 60, pinned: false, lifeArea: creative
                ),
                createdAt: planned
            ))
            let reading = Routine(
                title: "독서 연습",
                paceState: .maintenance,
                normalMinutes: 30,
                reducedMinutes: 30,
                minimumMinutes: 30,
                targetOccurrencesPerWeek: 2,
                lifeArea: creative,
                projectID: project.id,
                createdAt: typedIn
            )
            context.insert(reading)
            context.insert(RoutineOccurrence(
                routineIDSnapshot: reading.id,
                titleSnapshot: reading.title,
                plannedMinutesSnapshot: 30,
                routine: reading,
                scheduledBlock: plan(
                    reading.title, kind: .routineOccurrence, at: 1.5, minutes: 30, pinned: false, lifeArea: creative
                ),
                createdAt: planned
            ))
        }
        // An Apple Calendar event, 팀 회의 at 16:00–17:00 (2026-11-27), in the calendar whose block detail
        // renames a task or a routine.
        if ProcessInfo.processInfo.arguments.contains("-directAddAppleEventUITestFixture") {
            let start = referenceNow.addingTimeInterval(7 * 3_600)
            let event = ScheduledBlock(
                title: "팀 회의",
                kind: .appleFixed,
                constraint: .hard,
                availability: .busy,
                approvalSource: .calendarImport,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(3_600),
                timeZoneIdentifier: "Asia/Seoul",
                approvedAt: referenceNow,
                createdAt: referenceNow,
                updatedAt: referenceNow
            )
            context.insert(event)
            context.insert(ExternalEventLink(
                externalIdentifier: "fixture-team-meeting",
                acceptedContentHash: "fixture",
                calendarTitleSnapshot: "개인",
                scheduledBlock: event,
                createdAt: referenceNow,
                updatedAt: referenceNow
            ))
        }
        if usesConflictClarificationFixture {
            let step = WorkItem(
                title: "확인이 필요한 지난 작업",
                estimatedMinutes: 60,
                project: project,
                createdAt: referenceNow.addingTimeInterval(-3 * 3_600)
            )
            let pastBlock = ScheduledBlock(
                title: step.title,
                kind: .projectStepWork,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: referenceNow.addingTimeInterval(-2 * 3_600),
                plannedEnd: referenceNow.addingTimeInterval(-3_600),
                estimatedMinutes: 60,
                timeZoneIdentifier: "Asia/Seoul",
                blocksPlanning: true,
                approvedAt: referenceNow.addingTimeInterval(-3 * 3_600),
                createdAt: referenceNow.addingTimeInterval(-3 * 3_600)
            )
            let workBlock = ProjectWorkBlock(
                projectIDSnapshot: project.id,
                projectStepIDSnapshot: step.id,
                projectTitleSnapshot: project.title,
                stepTitleSnapshot: step.title,
                estimatedMinutesSnapshot: 60,
                projectStep: step,
                scheduledBlock: pastBlock,
                createdAt: referenceNow.addingTimeInterval(-3 * 3_600)
            )
            let intent = ConfirmedPlanningIntent(
                sourceKindRaw: ConfirmedPlanningIntentSourceKind.project.rawValue,
                sourceStableID: project.id,
                scopeRaw: ConfirmedPlanningIntentScopeKind.persistent.rawValue,
                strengthRaw: CommitmentStrength.required.rawValue,
                roleRaw: CommitmentRole.focus.rawValue,
                targetModeRaw: ConfirmedPlanningIntentTargetMode.band.rawValue,
                targetUnitRaw: ConfirmedPlanningIntentTargetUnit.duration.rawValue,
                minimumValue: 60,
                desiredValue: 60,
                targetHorizonRaw: ConfirmedPlanningIntentTargetHorizon.weekly.rawValue,
                confirmationOriginRaw: ConfirmedPlanningIntentOrigin.structuredUI.rawValue,
                confirmedAt: referenceNow.addingTimeInterval(-3 * 3_600),
                createdAt: referenceNow.addingTimeInterval(-3 * 3_600)
            )
            context.insert(step)
            context.insert(pastBlock)
            context.insert(workBlock)
            context.insert(intent)
        }
        if usesRealityConflictFixture {
            context.insert(ScheduledBlock(
                title: "집중 계획",
                kind: .flexibleWork,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: referenceNow,
                plannedEnd: referenceNow.addingTimeInterval(3_600),
                estimatedMinutes: 60,
                timeZoneIdentifier: "Asia/Seoul",
                isUserLocked: false,
                blocksPlanning: true,
                approvedAt: referenceNow,
                createdAt: referenceNow,
                updatedAt: referenceNow
            ))
            if ProcessInfo.processInfo.arguments.contains("-directAddTodayOverlapUITestFixture") {
                // 급한 미팅 as Direct Add saves it over 집중 계획 when 나중에 is chosen, so 일 opens
                // on the two at the same time.
                context.insert(ScheduledBlock(
                    title: "급한 미팅",
                    kind: .maruneFixed,
                    planState: .planned,
                    constraint: .hard,
                    timeSemantics: .absolute,
                    availability: .busy,
                    approvalSource: .directUser,
                    plannedStart: referenceNow,
                    plannedEnd: referenceNow.addingTimeInterval(3_600),
                    timeZoneIdentifier: "Asia/Seoul",
                    isUserLocked: true,
                    blocksPlanning: true,
                    approvedAt: referenceNow,
                    lifeArea: creative,
                    createdAt: referenceNow,
                    updatedAt: referenceNow
                ))
            }
        }
        if usesLifeFrameConflictFixture {
            // Overlaps the default 09:00–10:00 schedule for the life-frame review.
            context.insert(RecurringTimePattern(try! RecurringTimePatternValue(
                label: "아침 산책",
                kind: .lifeMaintenance,
                weekdays: RecurringWeekdaySet(bitmask: 0b1111111),
                timeShape: .fixed(startMinute: 9 * 60 + 30, durationMinutes: 30),
                treatment: .protected,
                origin: .manual,
                createdAt: referenceNow
            )))
        }
        if ProcessInfo.processInfo.arguments.contains("-lifeFrameListUITestFixture") {
            // The 보호 일정 list: a sleep stored on Monday to Wednesday (Sunday to Tuesday nights),
            // two 고정 items, and a 유동 one.
            for value in [
                try! RecurringTimePatternValue(
                    label: "수면",
                    kind: .sleep,
                    weekdays: RecurringWeekdaySet(bitmask: 0b0001110),
                    timeShape: .fixed(startMinute: 0, durationMinutes: 7 * 60 + 30),
                    treatment: .unavailable,
                    origin: .manual,
                    createdAt: referenceNow
                ),
                try! RecurringTimePatternValue(
                    label: "학교",
                    kind: .fixedCommitment,
                    weekdays: RecurringWeekdaySet(bitmask: 0b0000100),
                    timeShape: .fixed(startMinute: 13 * 60, durationMinutes: 150),
                    treatment: .unavailable,
                    activeStartDateKey: "2026-09-01",
                    activeEndDateKey: "2026-12-18",
                    origin: .manual,
                    createdAt: referenceNow
                ),
                try! RecurringTimePatternValue(
                    label: "아침 산책",
                    kind: .lifeMaintenance,
                    weekdays: RecurringWeekdaySet(bitmask: 0b1111111),
                    timeShape: .fixed(startMinute: 9 * 60 + 30, durationMinutes: 30),
                    treatment: .protected,
                    origin: .manual,
                    createdAt: referenceNow
                ),
                try! RecurringTimePatternValue(
                    label: "저녁",
                    kind: .meal,
                    weekdays: RecurringWeekdaySet(bitmask: 0b1111111),
                    timeShape: .flexibleProtected(
                        windowStartMinute: 18 * 60 + 30,
                        windowLengthMinutes: 90,
                        requiredProtectedMinutes: 60
                    ),
                    treatment: .protected,
                    origin: .manual,
                    createdAt: referenceNow
                ),
            ] {
                context.insert(RecurringTimePattern(value))
            }
        }
        // An approved 뜨개질 at 09:30 sits in the week's only free stretch, Monday
        // 09:00–10:30, so the default 09:00 schedule leaves it no place (2026-11-08).
        if ProcessInfo.processInfo.arguments.contains(
            "-directAddUnplaceableRoutineUITestFixture"
        ) {
            // 달리기 has no duration, which would stop the plan before it is proposed.
            if let routine { context.delete(routine) }
            let knitting = Routine(
                title: "뜨개질 연습",
                paceState: .maintenance,
                normalMinutes: 60,
                reducedMinutes: 60,
                minimumMinutes: 60,
                targetOccurrencesPerWeek: 1,
                lifeArea: creative,
                createdAt: referenceNow
            )
            let start = referenceNow.addingTimeInterval(30 * 60)
            let block = ScheduledBlock(
                title: knitting.title,
                kind: .routineOccurrence,
                planState: .planned,
                constraint: .flexible,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: .planningProposal,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(3_600),
                estimatedMinutes: 60,
                timeZoneIdentifier: "Asia/Seoul",
                isUserLocked: false,
                blocksPlanning: true,
                approvedAt: referenceNow,
                lifeArea: creative,
                createdAt: referenceNow,
                updatedAt: referenceNow
            )
            let occurrence = RoutineOccurrence(
                routineIDSnapshot: knitting.id,
                titleSnapshot: knitting.title,
                plannedMinutesSnapshot: 60,
                routine: knitting,
                scheduledBlock: block,
                createdAt: referenceNow
            )
            block.routineOccurrence = occurrence
            context.insert(knitting)
            context.insert(block)
            context.insert(occurrence)
            let monday = try! RecurringWeekdaySet(bitmask: 1 << 1)
            let laterDays = try! RecurringWeekdaySet(bitmask: 0b111_1101)
            for (weekdays, startMinute, minutes) in [
                (monday, 0, 9 * 60),
                (monday, 10 * 60 + 30, 13 * 60 + 30),
                (laterDays, 0, 24 * 60),
            ] {
                context.insert(RecurringTimePattern(try! RecurringTimePatternValue(
                    label: "막힌 시간",
                    kind: .fixedCommitment,
                    weekdays: weekdays,
                    timeShape: .fixed(startMinute: startMinute, durationMinutes: minutes),
                    treatment: .unavailable,
                    origin: .manual,
                    createdAt: referenceNow
                )))
            }
        }
        // A tight week (2026-11-22), as `PersonalMVPJourneyTests` has it: on Thursday night, Friday to
        // Sunday each have room for one occurrence of an hour, 09:00–10:30, and two routines made
        // before the one-length rule keep their stored 30 and 15 minutes. The half hours left over let
        // the count of minutes grant every occurrence, so only placing them finds that one does not
        // fit. (Until step 1 a free next Monday to Wednesday did that; the plan now ends on Sunday.)
        if isTightWeek {
            // 달리기 has no duration, which would stop the plan before it is proposed.
            if let routine { context.delete(routine) }
            for (title, times) in [("자주", 3), ("가끔", 1)] {
                context.insert(Routine(
                    title: title,
                    paceState: .maintenance,
                    normalMinutes: 60,
                    reducedMinutes: 30,
                    minimumMinutes: 15,
                    targetOccurrencesPerWeek: times,
                    sortOrder: title == "자주" ? 0 : 1,
                    lifeArea: health,
                    createdAt: referenceNow
                ))
            }
            let thursday = try! RecurringWeekdaySet(bitmask: 1 << 4)
            let fridayToSunday = try! RecurringWeekdaySet(bitmask: 0b110_0001)
            for (weekdays, startMinute, minutes) in [
                (thursday, 0, 24 * 60),
                (fridayToSunday, 0, 9 * 60),
                (fridayToSunday, 10 * 60 + 30, 13 * 60 + 30),
            ] {
                context.insert(RecurringTimePattern(try! RecurringTimePatternValue(
                    label: "막힌 시간",
                    kind: .fixedCommitment,
                    weekdays: weekdays,
                    timeShape: .fixed(startMinute: startMinute, durationMinutes: minutes),
                    treatment: .unavailable,
                    origin: .manual,
                    createdAt: referenceNow
                )))
            }
        }
        try! context.save()

        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        let store = persistence.planningOwner
        let planning = isTightWeek
            ? PlanningCommandDataSource(store: store, calendar: calendar, currentTimeProvider: { referenceNow })
            : PlanningCommandDataSource(store: store, calendar: calendar)
        let core = MaruneCoreExperienceView(
            executionDataSource: nil,
            calendarDataSource: ScheduleCalendarDataSource(
                scheduleStore: store,
                planningDataSource: planning,
                calendar: calendar,
                now: { referenceNow }
            ),
            proposalDataSource: nil,
            reviewDataSource: planning.review,
            calendar: calendar,
            now: { referenceNow },
            refreshesOnForeground: false,
            planningDataSource: planning,
            planningContent: { onApplied, planAdjustmentDestination in
                AnyView(PlanningCommandView(
                    dataSource: planning,
                    calendar: calendar,
                    now: { referenceNow },
                    planAdjustmentDestination: planAdjustmentDestination,
                    onApplied: onApplied
                ))
            },
            managementContent: { _ in
                AnyView(ManagementView(
                    context: context,
                    planningOwner: store,
                    operationalGate: persistence.operationalGate,
                    generationBootstrap: nil,
                    activeGeneration: nil,
                    restoreActivationNotice: nil
                ))
            },
            directAddContent: { initialKind, initialInterval, onPlanAdjustmentRequested in
                AnyView(DirectAddFlowView(
                    scheduleStore: store,
                    planningDataSource: planning,
                    operationalGate: persistence.operationalGate,
                    initialKind: initialKind,
                    initialInterval: initialInterval,
                    calendar: calendar,
                    now: { referenceNow },
                    onPlanAdjustmentRequested: onPlanAdjustmentRequested
                ))
            }
        )
        return core.modelContainer(persistence.container)
    }

    /// Thursday 21:00 of the fixture's week, for the tight week.
    private static func tightWeekDate() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar.date(from: DateComponents(
            year: 2026,
            month: 9,
            day: 10,
            hour: 21
        ))!
    }

    private static func fixtureDate() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Seoul")!
        return calendar.date(from: DateComponents(
            year: 2026,
            month: 9,
            day: 7,
            hour: 9
        ))!
    }
}
#endif
