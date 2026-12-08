#if DEBUG
import SwiftData
import SwiftUI

/// Every feature of Today in one week, to try by hand (박건, 2026-12-01). The week sits around the
/// launch time in an in-memory store under the app's own core, so recording, 다시 잡기, and 옮길 계획
/// 보기 work as they do in use. Launch with `-uiTestingInMemoryStore -todayShowcase`, which leaves
/// the device's own store closed. `-todayShowcaseBase 19:15` lays the week around that time today,
/// so a relaunch for a new build keeps the times of the last one. `-todayShowcaseNow 14:30` starts
/// the app's clock at that time today, so at night the week does not fall on 수면 (박건, 2026-12-03).
/// Its two events from Apple Calendar
/// are 일정 as the copy leaves them; with `-todayShowcaseLegacyImports` they are imports from before
/// the copy, so the move of earlier imports opens at launch.
enum TodayShowcaseFixture {
    static let argument = "-todayShowcase"
    static let legacyImportsArgument = "-todayShowcaseLegacyImports"

    @MainActor
    static func makeView() -> some View {
        let persistence = try! PersistenceController.preview()
        let calendar = Calendar.current
        let now = clock(calendar)
        seed(
            persistence.container.mainContext,
            now: time("todayShowcaseBase", calendar) ?? now(),
            calendar: calendar,
            legacyImports: ProcessInfo.processInfo.arguments.contains(legacyImportsArgument)
        )
        let planning = PlanningCommandDataSource(
            store: persistence.planningOwner,
            calendar: calendar,
            currentTimeProvider: now
        )
        return PlanningInteractionCoreHost(
            persistence: persistence,
            planningDataSource: planning,
            calendar: calendar,
            now: now
        )
        .modelContainer(persistence.container)
    }

    /// The device's clock, or one that starts at the `-todayShowcaseNow` time and runs on.
    private static func clock(_ calendar: Calendar) -> @Sendable () -> Date {
        guard let start = time("todayShowcaseNow", calendar) else { return Date.init }
        // Whole minutes, so the app's minutes turn when the device's do.
        let shift = (start.timeIntervalSinceNow / 60).rounded() * 60
        return { Date().addingTimeInterval(shift) }
    }

    /// Today at the time of an argument, which arrives through the argument domain.
    private static func time(_ argument: String, _ calendar: Calendar) -> Date? {
        guard let text = UserDefaults.standard.string(forKey: argument) else { return nil }
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return calendar.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }

    @MainActor
    private static func seed(_ context: ModelContext, now: Date, calendar: Calendar, legacyImports: Bool) {
        let today = calendar.startOfDay(for: now)
        let made = calendar.date(byAdding: .day, value: -7, to: today)!
        // A 할 일's blocks were planned a day after it was made: one made with its 할 일 reads as an
        // 일정 from +, which 다시 잡기 does not offer (WorkItemScheduleEntry).
        let planned = calendar.date(byAdding: .day, value: 1, to: made)!
        let zone = calendar.timeZone.identifier
        // Today's plans sit around the quarter hour at or before now, so whenever it is launched one
        // is under way, some have ended, and some are still to come.
        let quarter: TimeInterval = 15 * 60
        let base = Date(timeIntervalSinceReferenceDate:
            (now.timeIntervalSinceReferenceDate / quarter).rounded(.down) * quarter)

        func around(_ minutes: Int) -> Date {
            base.addingTimeInterval(TimeInterval(minutes * 60))
        }
        func on(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            calendar.date(byAdding: DateComponents(day: day, hour: hour, minute: minute), to: today)!
        }
        func key(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year!, parts.month!, parts.day!)
        }

        let areas = [
            ("창작", "paintpalette"), ("커리어·학업", "graduationcap"), ("건강", "heart"), ("생활", "house"),
        ].enumerated().map { index, area in
            LifeArea(
                name: area.0,
                sortOrder: index,
                symbolName: area.1,
                createdAt: made,
                colorHex: LifeAreaColor.presets[index].hex
            )
        }
        for area in areas { context.insert(area) }
        let (creative, study, health, living) = (areas[0], areas[1], areas[2], areas[3])
        let album = Project(
            title: "앨범 데모 완성", status: .active, paceState: .frontline, lifeArea: creative, createdAt: made
        )
        context.insert(album)

        // 수면 every night, and 수업 today and two days on, with 30 minutes of 이동 before and after.
        let weekday = calendar.component(.weekday, from: today) - 1
        let classTime = calendar.dateComponents([.hour, .minute], from: around(-360))
        for value in [
            try! RecurringTimePatternValue(
                label: "수면",
                kind: .sleep,
                weekdays: RecurringWeekdaySet(bitmask: 0b111_1111),
                timeShape: .fixed(startMinute: 23 * 60, durationMinutes: 8 * 60),
                treatment: .unavailable,
                origin: .manual,
                createdAt: made
            ),
            try! RecurringTimePatternValue(
                label: "수업",
                kind: .fixedCommitment,
                weekdays: RecurringWeekdaySet(bitmask: (1 << weekday) | (1 << ((weekday + 2) % 7))),
                timeShape: .fixed(
                    startMinute: max(30, classTime.hour! * 60 + classTime.minute!),
                    durationMinutes: 90
                ),
                treatment: .unavailable,
                travelBeforeMinutes: 30,
                travelAfterMinutes: 30,
                origin: .manual,
                lifeAreaID: study.id,
                createdAt: made
            ),
        ] {
            context.insert(RecurringTimePattern(value))
        }

        func routine(_ title: String, _ area: LifeArea, minutes: Int, times: Int, project: Project? = nil) -> Routine {
            let routine = Routine(
                title: title,
                paceState: .maintenance,
                normalMinutes: minutes,
                reducedMinutes: minutes,
                minimumMinutes: minutes,
                targetOccurrencesPerWeek: times,
                lifeArea: area,
                projectID: project?.id,
                createdAt: made
            )
            context.insert(routine)
            return routine
        }
        func task(_ title: String, _ area: LifeArea, minutes: Int, project: Project? = nil) -> WorkItem {
            let item = WorkItem(
                title: title,
                estimatedMinutes: minutes,
                project: project,
                standaloneLifeArea: project == nil ? area : nil,
                createdAt: made
            )
            context.insert(item)
            return item
        }
        @discardableResult
        func makeBlock(
            _ title: String,
            _ kind: ScheduledBlockKind,
            at start: Date,
            minutes: Int,
            area: LifeArea?,
            constraint: ScheduleConstraint = .flexible,
            source: ScheduleApprovalSource = .planningProposal,
            pinned: Bool = false,
            location: String? = nil
        ) -> ScheduledBlock {
            let scheduled = ScheduledBlock(
                title: title,
                location: location,
                kind: kind,
                planState: .planned,
                constraint: constraint,
                timeSemantics: .absolute,
                availability: .busy,
                approvalSource: source,
                plannedStart: start,
                plannedEnd: start.addingTimeInterval(TimeInterval(minutes * 60)),
                estimatedMinutes: constraint == .flexible ? minutes : nil,
                timeZoneIdentifier: zone,
                isUserLocked: pinned,
                blocksPlanning: true,
                approvedAt: made,
                lifeArea: area,
                createdAt: made,
                updatedAt: made
            )
            context.insert(scheduled)
            return scheduled
        }
        func link(_ event: ScheduledBlock) {
            context.insert(ExternalEventLink(
                externalIdentifier: "showcase-\(event.id.uuidString)",
                acceptedContentHash: "showcase",
                calendarTitleSnapshot: "개인",
                scheduledBlock: event,
                createdAt: made,
                updatedAt: made
            ))
        }
        @discardableResult
        func plan(_ item: WorkItem, at start: Date, minutes: Int, area: LifeArea) -> ScheduledBlock {
            let scheduled = makeBlock(item.title, .projectStepWork, at: start, minutes: minutes, area: area)
            context.insert(ProjectWorkBlock(
                projectIDSnapshot: item.project?.id,
                projectStepIDSnapshot: item.id,
                projectTitleSnapshot: item.project?.title,
                stepTitleSnapshot: item.title,
                estimatedMinutesSnapshot: minutes,
                projectStep: item,
                scheduledBlock: scheduled,
                createdAt: planned
            ))
            return scheduled
        }
        @discardableResult
        func occur(
            _ routine: Routine, at start: Date, minutes: Int, area: LifeArea, pinned: Bool = false
        ) -> ScheduledBlock {
            let scheduled = makeBlock(
                routine.title, .routineOccurrence, at: start, minutes: minutes, area: area, pinned: pinned
            )
            let occurrence = RoutineOccurrence(
                routineIDSnapshot: routine.id,
                titleSnapshot: routine.title,
                plannedMinutesSnapshot: minutes,
                routine: routine,
                scheduledBlock: scheduled,
                createdAt: made
            )
            scheduled.routineOccurrence = occurrence
            context.insert(occurrence)
            return scheduled
        }
        // An event of the 개인 calendar: an import from before the copy, or the 일정 the copy makes in
        // 생활, the 카테고리 picked for that calendar, with where it came from (slice 4's shape).
        func apple(_ title: String, at start: Date, minutes: Int) {
            guard !legacyImports else {
                link(makeBlock(
                    title, .appleFixed, at: start, minutes: minutes, area: nil, constraint: .hard, source: .calendarImport
                ))
                return
            }
            let item = WorkItem(title: title, estimatedMinutes: minutes, standaloneLifeArea: living, createdAt: made)
            context.insert(item)
            let scheduled = makeBlock(
                title, .projectStepWork, at: start, minutes: minutes, area: living,
                constraint: .hard, source: .directUser, pinned: true
            )
            scheduled.estimatedMinutes = minutes
            context.insert(ProjectWorkBlock(
                projectStepIDSnapshot: item.id,
                stepTitleSnapshot: title,
                estimatedMinutesSnapshot: minutes,
                projectStep: item,
                scheduledBlock: scheduled,
                createdAt: made
            ))
            context.insert(ImportOrigin(
                originKey: OutsideCalendarEvent.originKey(
                    source: OutsideCalendarEvent.eventKitSource,
                    identifier: "showcase-\(scheduled.id.uuidString)",
                    occurrenceDateKey: nil
                ),
                scheduledBlockID: scheduled.id,
                createdAt: made
            ))
        }
        // A 메모 as Marune keeps one (2026-12-01), in a 카테고리 when one is given.
        func memo(_ title: String, day: Int, days: Int = 1, area: LifeArea? = nil) {
            let start = calendar.date(byAdding: .day, value: day, to: today)!
            let end = calendar.date(byAdding: .day, value: day + days, to: today)!
            context.insert(ScheduledBlock(
                title: title,
                kind: .maruneFixed,
                constraint: .hard,
                timeSemantics: .allDay,
                availability: .free,
                approvalSource: .directUser,
                plannedStart: start,
                plannedEnd: end,
                timeZoneIdentifier: zone,
                isAllDay: true,
                allDayStartDateKey: key(start),
                allDayEndDateKey: key(end),
                isUserLocked: false,
                blocksPlanning: false,
                approvedAt: made,
                lifeArea: area,
                createdAt: made,
                updatedAt: made
            ))
        }
        // A record as Today saves one, five minutes after the block ends.
        func record(
            _ scheduled: ScheduledBlock,
            _ state: ExecutionState,
            minutes: Int,
            area: LifeArea,
            routine: Routine? = nil,
            item: WorkItem? = nil
        ) {
            let at = scheduled.plannedEnd.addingTimeInterval(5 * 60)
            context.insert(ExecutionRecord(
                executionState: state,
                source: .manualDuration,
                scheduledBlockIDSnapshot: scheduled.id,
                actualDurationSeconds: minutes * 60,
                titleSnapshot: scheduled.title,
                originKind: scheduled.kind,
                routineIDSnapshot: routine?.id,
                projectStepIDSnapshot: item?.id,
                lifeAreaIDSnapshot: area.id,
                plannedStartSnapshot: scheduled.plannedStart,
                plannedEndSnapshot: scheduled.plannedEnd,
                finalizedAt: at,
                scheduledBlock: scheduled,
                createdAt: at
            ))
        }

        let meditation = routine("명상", health, minutes: 30, times: 5)
        let stretching = routine("스트레칭", health, minutes: 30, times: 3)
        let running = routine("달리기", health, minutes: 60, times: 2)
        let reading = routine("독서 연습", creative, minutes: 30, times: 3, project: album)
        let mixing = task("앨범 믹스", creative, minutes: 180, project: album)
        let research = task("자료 조사", creative, minutes: 120)
        let draft = task("보고서 초안", study, minutes: 120)
        let email = task("이메일 정리", living, minutes: 30)
        let rehearsal = task("발표 연습", study, minutes: 60)
        let slides = task("발표 자료 만들기", study, minutes: 60)
        let finishing = task("보고서 마무리", study, minutes: 60)
        let weekly = task("주간 정리", living, minutes: 60)

        // Today: 완료, 못 함, and 일부 (with 다시 잡기); two that ended with no record; one under way;
        // a Marune plan over an event from Apple Calendar; a pinned routine; an 일정 with a place; and a 메모.
        record(occur(meditation, at: around(-420), minutes: 30, area: health), .completed,
               minutes: 30, area: health, routine: meditation)
        plan(draft, at: around(-240), minutes: 60, area: study)
        plan(email, at: around(-180), minutes: 30, area: living)
        record(occur(stretching, at: around(-150), minutes: 30, area: health), .notDone,
               minutes: 0, area: health, routine: stretching)
        record(plan(research, at: around(-120), minutes: 60, area: creative), .partial,
               minutes: 30, area: creative, item: research)
        plan(mixing, at: around(-45), minutes: 90, area: creative)
        apple("팀 회의", at: around(135), minutes: 60)
        plan(rehearsal, at: around(165), minutes: 60, area: study)
        occur(reading, at: around(255), minutes: 30, area: creative, pinned: true)
        makeBlock("친구 저녁", .maruneFixed, at: around(315), minutes: 90, area: living,
                  constraint: .hard, source: .directUser, pinned: true, location: "성수동")
        memo("엄마 생신", day: 0, area: living)

        // The days before, with their records, and the rest of the week, for 주.
        record(occur(meditation, at: on(-2, 7, 30), minutes: 30, area: health), .completed,
               minutes: 30, area: health, routine: meditation)
        record(plan(draft, at: on(-2, 14), minutes: 60, area: study), .partial,
               minutes: 40, area: study, item: draft)
        record(occur(meditation, at: on(-1, 7, 30), minutes: 30, area: health), .completed,
               minutes: 30, area: health, routine: meditation)
        record(plan(research, at: on(-1, 10), minutes: 60, area: creative), .completed,
               minutes: 60, area: creative, item: research)
        record(occur(stretching, at: on(-1, 15), minutes: 30, area: health), .completed,
               minutes: 30, area: health, routine: stretching)
        record(occur(reading, at: on(-1, 19), minutes: 30, area: creative), .notDone,
               minutes: 0, area: creative, routine: reading)
        occur(meditation, at: on(1, 7, 30), minutes: 30, area: health)
        plan(slides, at: on(1, 10), minutes: 60, area: study)
        occur(stretching, at: on(1, 15), minutes: 30, area: health)
        occur(meditation, at: on(2, 7, 30), minutes: 30, area: health)
        plan(mixing, at: on(2, 14), minutes: 90, area: creative)
        occur(meditation, at: on(3, 7, 30), minutes: 30, area: health)
        plan(finishing, at: on(3, 11), minutes: 60, area: study)
        occur(reading, at: on(3, 18), minutes: 30, area: creative)
        occur(running, at: on(4, 10), minutes: 60, area: health)
        occur(running, at: on(5, 10), minutes: 60, area: health)
        plan(weekly, at: on(5, 16), minutes: 60, area: living)
        memo("제주 여행", day: 2, days: 3, area: health)
        memo("월급날", day: 3, area: study)
        memo("택배 도착", day: 3)

        // Later in the month, for 월: a day with more than its cell holds, and 일정 and 메모.
        makeBlock("보고서 제출", .maruneFixed, at: on(7, 10), minutes: 60, area: study,
                  constraint: .hard, source: .directUser, pinned: true)
        occur(meditation, at: on(9, 7, 30), minutes: 30, area: health)
        plan(mixing, at: on(9, 14), minutes: 90, area: creative)
        apple("치과", at: on(9, 16, 30), minutes: 60)
        occur(reading, at: on(9, 18), minutes: 30, area: creative)
        memo("가족 모임", day: 12, area: living)
        makeBlock("송년회", .maruneFixed, at: on(16, 19), minutes: 120, area: living,
                  constraint: .hard, source: .directUser, pinned: true, location: "강남역")
        memo("연말 휴가", day: 20, days: 4, area: health)

        try! context.save()
    }
}
#endif
